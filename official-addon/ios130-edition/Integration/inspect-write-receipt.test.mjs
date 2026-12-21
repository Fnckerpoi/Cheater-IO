import test from "node:test"
import assert from "node:assert/strict"
import { classify } from "./inspect-write-receipt.mjs"

const appId = "com.cheaterio.widgetprobe"
const activeDigest = "82715f7be139650f138c86fecfce4e451dfb218086af337c9692d02c8467dc7a"
const device = { appId, serverId: "test", device: { id: "fixture", foreground: true },
  lastResult: { appId, deploymentId: "a", activeDigest, ok: true, phase: "running", runtimeActive: true } }
const received = "手机已接收 2/2，未发送至眼镜"
function page(status) {
  const nodes = ["586 前台双栏  /  0.3.4+9", "启动自动同步", "停止同步", status].map(text =>
    ({ nodeType: "Text", layoutStatus: "ready", properties: { text } }))
  return { ok: true, result: { nodes, target: "phone", packageId: appId, displayed: true } }
}

test("classify only the verified status label", () => {
  for (const [status, state] of [[received, "phone-received"], ["手机已接收 1/2", "partial"],
    ["手机写入测试 · 发送 2/2", "sending"], ["自动同步 · 已同步 13:22:28", "read-only"],
    ["写入测试停止 · secret", "write-stopped"], [received + " secret", "no-receipt"]]) {
    const ui = page(status)
    ui.result.nodes.unshift({ nodeType: "TextField", layoutStatus: "ready", properties: { text: received } })
    const result = classify(device, ui, device)
    assert.equal(result.state, state)
    assert.ok(!JSON.stringify(result).includes("secret"))
  }
})

test("classify stop signals without asserting a manual revocation or copying arbitrary text", () => {
  for (const [label, reason] of [["配对无效", "pairing-invalid"], ["TLS ECONNREFUSED", "connection-refused"],
    ["TLS 握手超时", "timeout"], ["TLS ETIMEDOUT", "timeout"], ["超时", "timeout"],
    ["TLS ECONNRESET", "disconnected"], ["断流", "disconnected"], ["格式错误", "protocol-error"],
    ["配对无效 secret", "unknown"], ["TLS ECONNREFUSED secret", "unknown"], ["", "unknown"]]) {
    const ui = page("写入测试停止 · " + label)
    const result = classify(device, ui, device)
    assert.deepEqual(result, { version: "0.3.4+9", digest: activeDigest, target: "phone", state: "write-stopped", reason })
    assert.deepEqual(classify(device, ui, { ...device, device: null }), { state: "unconfirmed" })
  }
})

test("reject a stale deployment, wrong build, lost connection or hidden page", () => {
  for (const change of [{ serverId: "other" }, { device: null }, { device: { id: "fixture", foreground: false } },
    { device: { id: "other", foreground: true } }, { lastResult: { ...device.lastResult, deploymentId: "b" } },
    { lastResult: { ...device.lastResult, activeDigest: "other" } }]) {
    assert.equal(classify(device, page(received), { ...device, ...change }).state, "unconfirmed")
  }
  for (const change of [{ target: "glasses" }, { displayed: false }, { packageId: "other" }, { nodes: [] }]) {
    const ui = page(received)
    Object.assign(ui.result, change)
    assert.equal(classify(device, ui, device).state, "unconfirmed")
  }
})

test("pending or invalid input overrides a previous receipt without reading text", () => {
  for (const [placeholder, state] of [["已接收写入码，点启动发送两条模拟数据", "write-pending"],
    ["已接收 TLS 配对文本，请启动同步", "read-pending"], ["配对格式错误，请重新粘贴完整文本", "invalid-input"]]) {
    const ui = page(received)
    ui.result.nodes.splice(1, 0, { nodeType: "TextField", layoutStatus: "ready",
      properties: { obscureText: true, placeholder, text: "secret" } })
    const result = classify(device, ui, device)
    assert.equal(result.state, state)
    assert.equal(result.count, undefined)
    assert.ok(!JSON.stringify(result).includes("secret"))
  }
})

test("match the new version and digest together, reject deployment changes", () => {
  const activeDigest = "06955bec3f6fdc154ddf63348fcbb5ffff3d4fa818b5ad0da10589052c0a8af7"
  const current = { ...device, lastResult: { ...device.lastResult, activeDigest } }
  const ui = page("写入码已就绪，尚未发送")
  assert.equal(classify(current, ui, current).state, "unconfirmed")
  ui.result.nodes[0].properties.text = "586 前台双栏  /  0.3.5+10"
  assert.equal(classify(current, ui, current).state, "write-pending")
  assert.equal(classify(current, ui, device).state, "unconfirmed")
  ui.result.nodes.at(-1).properties.text = received
  assert.equal(classify(current, ui, current).state, "phone-received")
})
