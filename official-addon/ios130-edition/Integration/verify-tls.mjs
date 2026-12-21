// Run from the isolated directory described in widget-probe/README.md.
import { runLiveOnce } from "./widget-probe/smoke.mjs"
import { spawn } from "node:child_process"
import { once } from "node:events"
import { createInterface } from "node:readline"
import tls from "node:tls"
import assert from "node:assert/strict"

let priorCA
for (let round = 0; round < 2; round++) {
  const host = spawn("./sampleHost", [], { stdio: ["ignore", "pipe", "inherit"] })
  const done = once(host, "exit")
  const lines = createInterface({ input: host.stdout })
  try {
    const [text] = await Promise.race([once(lines, "line"), done.then(() => { throw Error("No listener") })])
    assert.ok(/^C586T1[|][a-f0-9]{32}[|]/.test(text) && text.length <= 1600)
    const [version, key, ca] = text.split("|")
    if (priorCA) {
      const stale = await runLiveOnce(tls, [version, key, priorCA].join("|"))
      assert.match(stale.status, /TLS/)
      assert.doesNotMatch(stale.status, /已同步/)
    }
    priorCA = ca
    const wrong = await runLiveOnce(tls, [version, "0".repeat(32), ca].join("|"))
    assert.match(wrong.status, /配对无效/)
    for (const expected of ["执行中", "已完成", "无数据"]) {
      const res = await runLiveOnce(tls, text)
      assert.match(res.status, /已同步/)
      assert.equal(res.aa, expected)
      assert.equal(res.temperature, expected === "无数据" ? "无数据" : "23.45 °C")
      assert.equal(res.pressure, expected === "无数据" ? "待采样" : "101.33 kPa")
    }
    assert.equal((await done)[0], 0)
  } finally {
    lines.close()
    if (host.exitCode === null) host.kill()
  }
}
console.log("Two loopback TLS sessions passed, including CA rotation, pairing rejection and empty data.")
