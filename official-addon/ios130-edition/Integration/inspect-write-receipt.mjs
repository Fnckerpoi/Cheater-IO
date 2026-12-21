import { execFileSync } from "node:child_process"
import { createHash } from "node:crypto"
import { readFileSync } from "node:fs"
import { resolve } from "node:path"
import { pathToFileURL } from "node:url"

const appId = "com.cheaterio.widgetprobe"
const versions = new Map([
  ["82715f7be139650f138c86fecfce4e451dfb218086af337c9692d02c8467dc7a", "0.3.4+9"],
  ["06955bec3f6fdc154ddf63348fcbb5ffff3d4fa818b5ad0da10589052c0a8af7", "0.3.5+10"]
])
const pending = new Map([
  ["已接收写入码，点启动发送两条模拟数据", "write-pending"],
  ["已接收 TLS 配对文本，请启动同步", "read-pending"],
  ["配对格式错误，请重新粘贴完整文本", "invalid-input"],
  ["写入码已就绪，尚未发送", "write-pending"],
  ["只读配对已就绪，尚未启动", "read-pending"],
  ["配对格式错误，尚未启动", "invalid-input"],
])

function active(d) {
  const r = d?.lastResult
  return d?.appId === appId && d.device?.foreground === true && r?.appId === appId &&
    r.phase === "running" && r.ok === true && r.runtimeActive === true && versions.has(r.activeDigest) &&
    !!r.deploymentId && !!d.device.id && !!d.serverId
}

// Do not persist arbitrary CLI output. In particular, a TextField can contain a pairing code.
export function classify(before, ui, after) {
  if (!active(before) || !active(after) || before.serverId !== after.serverId ||
      before.lastResult.activeDigest !== after.lastResult.activeDigest ||
      before.device.id !== after.device.id || before.lastResult.deploymentId !== after.lastResult.deploymentId) {
    return { state: "unconfirmed" }
  }
  const page = ui?.result
  if (ui?.ok !== true || page?.target !== "phone" || page.displayed !== true ||
      page.packageId !== appId || !Array.isArray(page.nodes)) return { state: "unconfirmed" }
  const digest = before.lastResult.activeDigest, version = versions.get(digest)
  const title = `586 前台双栏  /  ${version}`
  const labels = page.nodes.filter(n => n?.nodeType === "Text" && n.layoutStatus === "ready")
    .map(n => n.properties?.text).filter(t => typeof t === "string")
  const stop = labels.indexOf("停止同步")
  if (labels[0] !== title || stop < 2 || labels[stop - 1] !== "启动自动同步" ||
      stop !== labels.lastIndexOf("停止同步")) return { state: "unconfirmed" }
  const status = labels[stop + 1] ?? ""
  const base = { version, digest, target: "phone" }
  // Older clients may still display a previous receipt while a new pairing is pending.
  const inputs = page.nodes.filter(n => n?.nodeType === "TextField" && n.properties?.obscureText === true)
  if (inputs.length > 1) return { state: "unconfirmed" }
  const staged = pending.get(inputs[0]?.properties?.placeholder) ?? pending.get(status)
  if (staged) return { ...base, state: staged }
  const read = /^自动同步 · 已同步 ((?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d)$/.exec(status)
  if (read) return { ...base, state: "read-only", sampleTime: read[1] }
  if (status === "手机已接收 2/2，未发送至眼镜") return { ...base, state: "phone-received", count: 2 }
  if (status === "手机已接收 1/2") return { ...base, state: "partial", count: 1 }
  const prefix = "写入测试停止 · "
  if (status.startsWith(prefix)) {
    // The Host cancels the listener on revocation. A failed connection is not an authenticated denial.
    const cause = status.slice(prefix.length)
    let reason = "unknown"
    if (cause === "配对无效") reason = "pairing-invalid"
    else if (cause === "TLS ECONNREFUSED") reason = "connection-refused"
    else if (["TLS TIMEOUT", "TLS ETIMEDOUT", "TLS 握手超时", "超时"].includes(cause)) reason = "timeout"
    else if (["TLS CONNECTION_CLOSED", "TLS ECONNRESET", "断流"].includes(cause)) reason = "disconnected"
    else if (["格式错误", "签名无效", "加密不可用"].includes(cause)) reason = "protocol-error"
    return { ...base, state: "write-stopped", reason }
  }
  if (/^手机写入测试 · 发送 [12]\/2$/.test(status)) return { ...base, state: "sending" }
  return { ...base, state: "no-receipt" }
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  try {
    const project = resolve(process.argv[2])
    const cli = resolve(project, "node_modules/@rayneo/rapp-pack/packer/cli.mjs")
    if (![3, 4].includes(process.argv.length)) throw Error("Expected project and optional pushed RPK")
    // DevTool push does not replace the watched project’s cached build. Pin the supplied package separately.
    const archive = process.argv[3] ? resolve(process.argv[3]) : resolve(project, "build/widget-probe.rpk")
    const digest = createHash("sha256").update(readFileSync(archive)).digest("hex")
    if (!versions.has(digest)) throw Error("Package mismatch")
    const query = (...args) => JSON.parse(execFileSync(process.execPath, [cli, ...args, "--project", project],
      { cwd: project, timeout: 18000, maxBuffer: 1048576, stdio: ["ignore", "pipe", "pipe"] }))
    const before = query("devices")
    const receipt = active(before) && before.lastResult.activeDigest === digest
      ? classify(before, query("ui", "summarize", "--target", "phone", "--json"),
      query("devices")) : { state: "unconfirmed" }
    console.log(JSON.stringify({ observedAt: new Date().toISOString(), ...receipt }))
    if (receipt.state === "unconfirmed") process.exitCode = 2
  } catch {
    console.error("No verified phone observation. Check the project, SDK and foreground connection.")
    process.exitCode = 2
  }
}
