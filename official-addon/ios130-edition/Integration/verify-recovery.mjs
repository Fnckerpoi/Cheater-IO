import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { once } from "node:events"
import { createInterface } from "node:readline"
import tls from "node:tls"
import { mountLive } from "./widget-probe/smoke.mjs"

const simulator = process.argv[2]
assert.ok(simulator, "Provide the UDID of a booted iOS simulator")
const host = spawn("xcrun", ["simctl", "spawn", simulator, `${process.cwd()}/sampleHostSim`, "--recovery"],
  { stdio: ["ignore", "pipe", "inherit"], timeout: 60000 })
const done = once(host, "exit")
const app = mountLive(tls, { setTimeout, clearTimeout, setInterval, clearInterval }, Date)
const lines = createInterface({ input: host.stdout })
const events = []
try {
  const [text] = await Promise.race([once(lines, "line"), done.then(() => { throw Error("No listener") })])
  assert.ok(/^C586T1[|][a-f0-9]{32}[|]/.test(text))
  const status = app.phone.liveStatus, set = status.set, start = Date.now()
  status.set = value => {
    set(value)
    // The display is updated immediately after the status notification.
    if (/已同步|后重试/.test(value)) queueMicrotask(() => {
      const { aa, temperature, pressure } = app.view()
      console.log(Date.now() - start, value, aa, temperature, pressure)
      events.push([value.includes("已同步"), aa, temperature, pressure])
    })
  }
  await app.start(text)
  const [code] = await done
  assert.equal(code, 0)
  assert.deepEqual(events, [
    [true, "执行中", "23.45 °C", "101.33 kPa"],
    [false, "不可用", "不可用", "待同步"],
    [true, "已完成", "23.45 °C", "101.33 kPa"],
    [true, "已完成", "无数据", "待采样"],
    [true, "无数据", "无数据", "待采样"],
  ])
  assert.equal(app.writes.length, 0)
  console.log("iOS simulator TLS, reconnect and independent expiry passed.")
} finally {
  lines.close()
  app.close()
  if (host.exitCode === null) host.kill()
}
