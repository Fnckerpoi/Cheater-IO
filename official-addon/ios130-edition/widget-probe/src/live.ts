import { Buffer, crypto, timers, tls, type TLSSocket } from "rapp"
import { parseSnapshot, timeLabel } from "./widgets"

const period = 2000, timeout = 4000, maxRetry = 16000
const nonce = /^[0-9a-f]{32}$/
export type Pairing = { key: string, ca: string }

export function parsePairing(text: string): Pairing | undefined {
  if (text.length > 1600 || !text.startsWith("C586T1|") || text[39] !== "|") return
  const key = text.slice(7, 39), encoded = text.slice(40)
  if (!nonce.test(key) || !encoded || encoded.length % 4 || !/^[A-Za-z0-9+/]+={0,2}$/.test(encoded)) return
  try {
    // Accept one canonical base64 DER sequence. TLS verifies the certificate and IP.
    const der = Buffer.from(encoded, "base64")
    if (der.toString("base64") !== encoded || der[0] !== 0x30) return
    const header = der[1] < 128 ? 2 : der[1] === 0x81 ? 3 : der[1] === 0x82 ? 4 : 0
    if (!header || der[header] !== 0x30) return
    const length = header === 2 ? der[1] : header === 3 ? der[2] : der[2] * 256 + der[3]
    if (header + length !== der.length || (header === 3 && length < 128) || (header === 4 && length < 256)) return
    const body = encoded.match(/.{1,64}/g)!.join("\n")
    return { key, ca: `-----BEGIN CERTIFICATE-----\n${body}\n-----END CERTIFICATE-----\n` }
  } catch { return }
}

export type WritePair = Pairing & { port: number }

export function parseWritePairing(text: string): WritePair | undefined {
  if (text.length > 1600 || !text.startsWith("C586W1|")) return
  const parts = text.split("|")
  const port = Number(parts[1])
  if (parts.length !== 4 || !Number.isInteger(port) || String(port) !== parts[1] || port < 1024 || port > 65535 || port === 8443) return
  const identity = parsePairing(`C586T1|${parts[2]}|${parts[3]}`)
  return identity && { ...identity, port }
}

function mac(key: string, message: string): string {
  return crypto.createHmac("sha256", key).update(message).digest("hex")
}

function matches(actual: string, expected: string): boolean {
  if (actual.length !== 64 || expected.length !== 64) return false
  let diff = 0
  for (let i = 0; i < 64; i++) diff |= actual.charCodeAt(i) ^ expected.charCodeAt(i)
  return diff === 0
}

// Each exchange owns its socket, subscriptions and one deadline for all phases.
// No native error text, frame or key is propagated to the management scene.
const socketErrors = ["INVALID_ARGUMENT", "INVALID_STATE", "PERMISSION_DENIED", "CONNECTION_CLOSED",
  "NETWORK_ERROR", "TIMEOUT", "RESOURCE_LIMIT", "UNSUPPORTED", "STOPPED", "HOST_ERROR", "METHOD_NOT_FOUND",
  "ECONNREFUSED", "ECONNRESET", "ETIMEDOUT", "ERR_TLS_CERT_ALTNAME_INVALID", "CERT_HAS_EXPIRED",
  "UNABLE_TO_VERIFY_LEAF_SIGNATURE", "SELF_SIGNED_CERT_IN_CHAIN", "UNABLE_TO_GET_ISSUER_CERT_LOCALLY"] as const
function connectionError(error: unknown) {
  const code = (error as { code?: unknown } | null)?.code
  const safe = socketErrors.find(value => value === code)
  return safe ? `TLS ${safe}` as const : "TLS 连接失败"
}

type LiveError = ReturnType<typeof connectionError> | "TLS 验证失败" | "TLS 握手超时" | "断流" | "超时"
  | "格式错误" | "配对无效" | "签名无效" | "加密不可用"
type Result = { raw: string } | { error: LiveError }
class Exchange {
  readonly started = Date.now()
  private socket?: TLSSocket
  private timer?: ReturnType<typeof timers.setTimeout>
  private secure = false
  private line = ""
  private challenge = ""
  private done = false

  constructor(private key: string, private readonly finish: (result: Result) => void, private readonly writeIndex?: 1 | 2) {}

  private readonly onSecure = () => {
    if (this.done) return
    if (this.expired()) return this.fail("TLS 握手超时")
    if (this.socket?.authorized !== true) return this.fail("TLS 验证失败")
    this.secure = true
  }
  private readonly onData = (bytes: Uint8Array) => this.receive(bytes)
  private readonly onError = (error: unknown) => this.fail(connectionError(error))
  private readonly onClose = () => this.fail(this.secure ? "断流" : "TLS 连接失败")

  start(ca: string, port = 8443): void {
    try {
      this.timer = timers.setTimeout(() => this.fail(this.secure ? "超时" : "TLS 握手超时"), timeout)
      const socket = this.socket = tls.connect({ host: "127.0.0.1", port, ca, rejectUnauthorized: true })
      socket.on("error", this.onError)
      socket.on("secureConnect", this.onSecure)
      socket.on("end", this.onClose)
      socket.on("close", this.onClose)
      socket.on("data", this.onData)
    } catch (error) { this.onError(error) }
  }

  cancel(): void {
    if (this.done) return
    this.done = true
    this.key = this.line = this.challenge = ""
    timers.clearTimeout(this.timer)
    const socket = this.socket
    this.socket = undefined
    if (!socket) return
    try {
      // A late stream error after destroy must not escape as an unhandled event.
      socket.on("error", ignoreLateError)
      socket.off("error", this.onError)
      socket.off("secureConnect", this.onSecure)
      socket.off("end", this.onClose)
      socket.off("close", this.onClose)
      socket.off("data", this.onData)
    } catch { /* Still destroy the stream. */ }
    try { socket.destroy() } catch { /* Already closed. */ }
  }

  private end(result: Result): void {
    if (this.done) return
    this.cancel()
    this.finish(result)
  }

  private fail(error: LiveError): void { this.end({ error }) }

  private expired(): boolean {
    const elapsed = Date.now() - this.started
    return elapsed < 0 || elapsed >= timeout
  }

  private receive(bytes: Uint8Array): void {
    if (this.done) return
    if (!this.secure || this.socket?.authorized !== true) return this.fail("TLS 验证失败")
    if (this.expired()) return this.fail("超时")
    // The server must wait for our authenticated query between its two lines.
    const limit = this.challenge ? 6 + 64 + 1 + 96 : 6 + 32
    for (let i = 0; i < bytes.length; i++) {
      const b = bytes[i]
      if (b === 10 && i === bytes.length - 1) {
        const line = this.line
        this.line = ""
        if (line === "C586E") return this.fail("配对无效")
        try { this.handleLine(line) } catch { this.fail("加密不可用") }
        return
      }
      if (b < 32 || b > 126 || this.line.length >= limit) return this.fail("格式错误")
      this.line += String.fromCharCode(b)
    }
  }

  private handleLine(line: string): void {
    if (this.writeIndex) {
      if (this.challenge) {
        if (line !== `R3OK|${this.writeIndex}`) return this.fail(line === "DENIED" ? "配对无效" : "格式错误")
        this.end({ raw: line })
        return
      }
      if (!nonce.test(line)) return this.fail("格式错误")
      this.challenge = line
      const at = Date.now()
      const [status, temp, pressure] = this.writeIndex === 1 ? ["running", 2571, 101920] : ["completed", 2603, 101870]
      const raw = `C586/1|${at}|${status}|${at}|${temp}|${pressure}`
      const tag = mac(this.key, `R3-WRITE|${line}|${raw}`)
      if (!/^[0-9a-f]{64}$/.test(tag)) return this.fail("加密不可用")
      this.socket?.write(Buffer.from(`${tag}|${raw}\n`, "utf8"), error => { if (error) this.onError(error) })
      return
    }
    if (!this.challenge) {
      if (!line.startsWith("C586N|") || !nonce.test(line.slice(6))) return this.fail("格式错误")
      const client = crypto.randomBytes(16).toString("hex")
      if (!nonce.test(client)) return this.fail("加密不可用")
      this.challenge = `${line.slice(6)}|${client}`
      const signature = mac(this.key, `Q|${this.challenge}`)
      if (!/^[0-9a-f]{64}$/.test(signature)) return this.fail("加密不可用")
      const query = `C586Q|${client}|${signature}\n`
      const bytes = new Uint8Array(query.length)
      for (let i = 0; i < bytes.length; i++) bytes[i] = query.charCodeAt(i)
      if (this.expired()) return this.fail("超时")
      if (!this.secure || this.socket?.authorized !== true) return this.fail("TLS 验证失败")
      try { this.socket.write(bytes, error => { if (error) this.onError(error) }) }
      catch (error) { this.fail(connectionError(error)) }
      return
    }
    if (!line.startsWith("C586R|") || line[70] !== "|") return this.fail("格式错误")
    const raw = line.slice(71)
    if (!matches(line.slice(6, 70), mac(this.key, `R|${this.challenge}|${raw}`))) return this.fail("签名无效")
    if (!parseSnapshot(raw, Date.now())) return this.fail("格式错误")
    if (this.expired()) return this.fail("超时")
    this.end({ raw })
  }
}

function ignoreLateError(): void {}

export class WriteTest {
  private exchange?: Exchange
  private timer?: ReturnType<typeof timers.setTimeout>
  private stopped = false

  constructor(private readonly notify: (status: string) => void) {}

  start(pair: WritePair, index: 1 | 2 = 1): void {
    if (this.stopped) return
    this.notify(`手机写入测试 · 发送 ${index}/2`)
    const exchange = this.exchange = new Exchange(pair.key, result => {
      if (this.stopped) return
      this.exchange = undefined
      if ("error" in result) {
        this.notify(`写入测试停止 · ${result.error}`)
        this.stop()
      } else if (index === 1) {
        this.notify("手机已接收 1/2")
        this.timer = timers.setTimeout(() => this.start(pair, 2), 500)
      } else {
        this.notify("手机已接收 2/2，未发送至眼镜")
        this.stop()
      }
    }, index)
    exchange.start(pair.ca, pair.port)
  }

  stop(): void {
    this.stopped = true
    timers.clearTimeout(this.timer)
    this.exchange?.cancel()
    this.exchange = undefined
  }
}

export class LiveSync {
  private exchange?: Exchange
  private next?: ReturnType<typeof timers.setTimeout>
  private retry = period
  private raw = ""
  private received = 0
  private visible = false

  constructor(private pairing: Pairing | undefined, private readonly report: (status: string) => void) {}

  snapshot(now: number): string {
    // A suspended JS runtime can miss both the visibility event and the timeout.
    if (now < this.received || now - this.received >= period + timeout) this.raw = ""
    return this.raw
  }

  setVisible(visible: boolean): void {
    if (!this.pairing || this.visible === visible) return
    this.visible = visible
    if (visible) this.poll()
    else { this.clear(); this.report("等待镜片可见") }
  }

  stop(): void {
    this.pairing = undefined
    this.clear()
  }

  private clear(): void {
    timers.clearTimeout(this.next)
    this.next = undefined
    this.exchange?.cancel()
    this.exchange = undefined
    this.raw = ""
    this.retry = period
  }

  private poll(): void {
    if (!this.pairing || !this.visible || this.exchange) return
    if (!this.snapshot(Date.now())) this.report("同步中…")
    const round = new Exchange(this.pairing.key, result => {
      if (this.exchange !== round) return
      this.exchange = undefined
      const now = Date.now()
      let delay: number, message: string
      if ("error" in result) {
        this.raw = ""
        delay = this.retry
        this.retry = Math.min(maxRetry, delay * 2)
        message = `${result.error} · ${delay / 1000} 秒后重试`
      } else {
        this.received = now
        this.raw = result.raw
        this.retry = period
        delay = Math.max(1, period - (now - round.started))
        message = `已同步 ${timeLabel(now)}`
      }
      const timer = this.next = timers.setTimeout(() => {
        if (this.next !== timer) return
        this.next = undefined
        this.poll()
      }, delay)
      this.report(message)
    })
    this.exchange = round
    round.start(this.pairing.ca)
  }
}
