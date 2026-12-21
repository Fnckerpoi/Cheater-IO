import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { once } from "node:events"
import { createInterface } from "node:readline"
import { createRequire } from "node:module"
import tls from "node:tls"
import crypto from "node:crypto"

// Only synthetic samples. Never print the pairing line, authorization data, or input text.
const { encode, signWrite } = createRequire(import.meta.url)(process.argv[3])
const { pathToFileURL } = await import("node:url")
const { mountLive } = await import(pathToFileURL(process.argv[4]))

async function direct(pair) {
  const [version, port, key, der] = pair.split("|")
  assert.ok(version === "C586W1")
  assert.ok(Number.isInteger(Number(port)) && Number(port) > 0 && Number(port) <= 65535)
  const ca = `-----BEGIN CERTIFICATE-----
${der.match(/.{1,64}/g).join("\n")}
-----END CERTIFICATE-----
`
  let captured
  async function exchange(raw, mode = "ok") {
    const s = tls.connect({ host: "127.0.0.1", port: Number(port), ca, rejectUnauthorized: true })
    s.setTimeout(2500, () => s.destroy(Error("Timeout")))
    let reader
    try {
      await once(s, "secureConnect")
      assert.ok(s.authorized)
      reader = createInterface({ input: s })
      const stream = reader[Symbol.asyncIterator]()
      const { value: challenge } = await stream.next()
      const message = mode === "replay" ? captured : signWrite(crypto, mode === "wrong" ? "0".repeat(32) : key, challenge, raw)
      if (mode === "first") captured = message
      s.write(message.slice(0, 11))
      s.write(message.slice(11))
      const { value } = await stream.next()
      if (!value) throw Error("Missing test reply")
      return value
    } finally { reader?.close(); s.destroy() }
  }
  const sample = (at, status, centiC, pa) => encode({ at, status, centiC, pa }).trimEnd()
  const at = Date.now()
  const one = sample(at, "running", 2571, 101920)
  const two = () => sample(Date.now(), "completed", 2603, 101870)
  async function denied(raw, mode) {
    if (await exchange(raw, mode) !== "DENIED") throw Error("Expected write refusal")
  }
  await denied(one, "wrong")
  await denied(sample(at - 15000, "running", 2571, 101920))
  await denied(sample(at + 60000, "running", 2571, 101920))
  await denied(one + "|unexpected")
  const first = await exchange(one, "first")
  await denied(two(), "replay")
  await denied(sample(at, "completed", 2603, 101870))
  await denied(sample(at - 1, "completed", 2603, 101870))
  await new Promise(resolve => setTimeout(resolve, 10))
  const second = await exchange(two())
  assert.equal(first, "R3OK|1")
  assert.equal(second, "R3OK|2")
}

async function compiled(pair) {
  const app = mountLive(tls, { setTimeout, clearTimeout, setInterval, clearInterval }, Date)
  let timer, off
  try {
    const terminal = new Promise((resolve, reject) => {
      timer = setTimeout(() => reject(Error("Client timed out")), 6500)
      off = app.phone.liveStatus.subscribe(value => {
        if (value.includes("写入测试停止")) reject(Error("Client rejected sample"))
        if (value === "手机已接收 2/2，未发送至眼镜") resolve()
      })
    })
    await Promise.all([terminal, app.start(pair)])
    assert.equal(app.writes.length, 0)
    assert.equal(app.view().heading, undefined)
    assert.ok(!JSON.stringify(app.logs).includes(pair.split("|")[2]))
  } finally { clearTimeout(timer); off?.(); app.close() }
}

async function check(mode, publish) {
  const args = [process.argv[2], "--tls-host", mode]
  if (process.argv[5]) args.unshift("xcrun", "simctl", "spawn", process.argv[5])
  const host = spawn(args[0], args.slice(1), { stdio: ["ignore", "pipe", "inherit"], timeout: 16000 })
  const done = once(host, "exit")
  const lines = createInterface({ input: host.stdout })
  const stream = lines[Symbol.asyncIterator]()
  try {
    const { value: pair } = await stream.next()
    if (!pair?.startsWith("C586W1|")) throw Error("Missing test grant")
    await publish(pair)
    const frames = []
    for await (const encoded of stream) frames.push(Buffer.from(encoded, "base64").toString("hex"))
    const [code] = await done
    assert.equal(code, 0, mode)
    assert.equal(frames.length, mode === "dual" ? 2 : 0, mode)
    for (const frame of frames) process.stdout.write(frame + "\n")
  } finally {
    lines.close()
    if (host.exitCode === null) host.kill()
    await done
  }
}

await check("dual", direct)
for (const mode of ["dual", "stock", "single", "wrongLayout", "unowned", "disconnected", "rejected"]) {
  await check(mode, compiled)
}
