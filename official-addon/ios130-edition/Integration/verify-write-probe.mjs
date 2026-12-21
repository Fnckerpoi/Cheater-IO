import { spawn } from "node:child_process"
import { once } from "node:events"
import { createInterface } from "node:readline"
import tls from "node:tls"
import assert from "node:assert/strict"
import { mountLive } from "./widget-probe/smoke.mjs"

const simulator = process.argv[2]
const host = simulator
  ? spawn("xcrun", ["simctl", "spawn", simulator, `${process.cwd()}/probeSimulator`],
          { stdio: ["ignore", "pipe", "inherit"], timeout: 40000 })
  : spawn("./writeHost", [], { stdio: ["ignore", "pipe", "inherit"], timeout: 25000 })
const finished = once(host, "exit")
const lines = createInterface({ input: host.stdout })
const stream = lines[Symbol.asyncIterator]()
const clientTimers = {
  setTimeout(fn, ms, ...args) {
    if (ms === 500 && hold) {
      const ticket = { fn, cancelled: false }
      hold(ticket)
      return ticket
    }
    return setTimeout(fn, ms, ...args)
  },
  clearTimeout(ticket) {
    if (ticket?.fn) ticket.cancelled = true
    else clearTimeout(ticket)
  },
  setInterval, clearInterval
}
let hold
// Observe only the outcome on the verified loopback connection. Never log codes or frames.
const outcomes = []
const observedTLS = {
  connect(options) {
    assert.ok(options.host === "127.0.0.1" && options.rejectUnauthorized === true && options.ca)
    const socket = tls.connect(options)
    const result = { secure: false, terminal: "none" }
    outcomes.push(result)
    socket.once("error", error => {
      if (!result.secure && error.code === "ECONNREFUSED") result.terminal = "connection-refused"
    })
    socket.once("secureConnect", () => { result.secure = socket.authorized === true })
    let buffer = "", challenged = false
    socket.on("data", bytes => {
      buffer += bytes.toString("ascii")
      if (buffer.length > 64) throw Error("Unexpected test reply length")
      while (buffer.includes("\n")) {
        const end = buffer.indexOf("\n")
        const line = buffer.slice(0, end)
        buffer = buffer.slice(end + 1)
        if (!challenged && /^[0-9a-f]{32}$/.test(line)) { challenged = true; continue }
        if (!result.secure || !challenged || result.terminal !== "none") throw Error("Unexpected test sequence")
        result.terminal = ["DENIED", "R3OK|1", "R3OK|2"].includes(line) ? line : "unknown"
      }
    })
    return socket
  }
}
const app = mountLive(observedTLS, clientTimers, Date)
async function firstOnly(pair) {
  let guard
  const held = new Promise((resolve, reject) => {
    hold = resolve
    guard = setTimeout(() => reject(Error("No first receipt")), 5000)
  })
  try {
    await app.start(pair)
    const ticket = await held
    assert.equal(app.view().status, "手机已接收 1/2")
    return ticket
  } finally { hold = undefined; clearTimeout(guard) }
}

async function nextGrant() {
  const { value } = await stream.next()
  if (!value || !value.startsWith("C586W1|")) throw Error("Test grant unavailable")
  return value
}
async function attempt(pair, expected) {
  const start = outcomes.length
  let timer, off
  const outcome = new Promise((resolve, reject) => {
    timer = setTimeout(() => reject(Error("No terminal phone receipt")), 6500)
    off = app.phone.liveStatus.subscribe(value => {
      if (value === "手机已接收 2/2，未发送至眼镜") resolve("accepted")
      else if (value === "写入测试停止 · 配对无效") resolve("denied")
      else if (value.startsWith("写入测试停止 · ")) resolve("stopped")
    })
  })
  try {
    await app.start(pair)
    const result = await outcome
    const attempts = outcomes.slice(start)
    if (expected === "closed") {
      assert.equal(result, "stopped")
      assert.deepEqual(attempts, [{ secure: false, terminal: "connection-refused" }])
    } else {
      assert.equal(result, expected)
      const replies = expected === "accepted" ? ["R3OK|1", "R3OK|2"] : ["DENIED"]
      assert.deepEqual(attempts, replies.map(terminal => ({ secure: true, terminal })))
    }
  } finally { clearTimeout(timer); off?.() }
}

try {
  const old = await nextGrant()
  const interrupted = await nextGrant()
  await attempt(old, "closed")
  const paused = await firstOnly(interrupted)
  const cancelled = await nextGrant()
  // The first grant has now been revoked. Its delayed second write must fail.
  const blocked = new Promise((resolve, reject) => {
    const guard = setTimeout(() => reject(Error("No refusal after revocation")), 5500)
    const off = app.phone.liveStatus.subscribe(value => {
      if (value.includes("写入测试停止") || value.includes("已接收 2/2")) {
        clearTimeout(guard)
        off()
        resolve(value.includes("写入测试停止"))
      }
    })
  })
  const midStart = outcomes.length
  paused.fn()
  assert.equal(await blocked, true)
  assert.deepEqual(outcomes.slice(midStart), [{ secure: false, terminal: "connection-refused" }])
  const pending = await firstOnly(cancelled)
  app.phone.stopLive()
  assert.equal(pending.cancelled, true)
  const pair = await nextGrant()
  // Even a late callback from a stopped client must be inert.
  const stopped = app.view().status
  pending.fn()
  assert.equal(app.view().status, stopped)
  const keys = [old, interrupted, cancelled, pair].map(v => v.split("|")[2])
  assert.equal(new Set(keys).size, 4)
  // Keep the active port and CA fixed. A closed port or a timeout must never count as DENIED.
  for (const key of [keys[0], keys[1], keys[2], "0".repeat(32)]) {
    const fields = pair.split("|")
    fields[2] = key
    await attempt(fields.join("|"), "denied")
  }
  await attempt(pair, "accepted")
  const [code] = await finished
  assert.equal(code, 0)
  await attempt(pair, "closed")
  assert.equal(app.writes.length, 0)
  assert.equal(app.view().heading, undefined)
  if (keys.some(key => JSON.stringify(app.logs).includes(key))) throw Error("Credential in logs")
  console.log("R3.4 passed: three revoked keys and one wrong key got DENIED over authenticated TLS, current key 2/2, old endpoints closed, cancellation, no storage or lens launch")
} finally {
  app.close()
  lines.close()
  if (host.exitCode === null) host.kill()
  await finished
}
