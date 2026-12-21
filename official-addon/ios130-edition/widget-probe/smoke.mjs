import assert from "node:assert/strict"
import crypto from "node:crypto"
import { EventEmitter } from "node:events"
import { rootCertificates } from "node:tls"
import { readFileSync } from "node:fs"
import { runInNewContext } from "node:vm"

// Run only against this project’s freshly built, trusted SDK output.
const read = file => readFileSync(new URL(`build/intermediate/${file}`, import.meta.url), "utf8")
const index = JSON.parse(read("widgets.json"))
assert.deepEqual(index.entries.sort(), ["src/widgets.ts#AAWidget", "src/widgets.ts#ScadaWidget"])
const manifest = JSON.parse(read("manifest.json"))
assert.deepEqual(manifest.permissions, [])
assert.deepEqual(manifest.networkHosts, ["127.0.0.1"])
assert.equal(manifest.version, "0.3.5+10")

const saved = new Map()
const list = [{ instanceId: "unknown", deviceSync: "stored" }]
const calls = []
const text = []
let clock = 1700000004000, pending, visible = false
const previews = new Map()
class FakeDate extends Date { static now() { return clock } }
let scene, panel, tickPanel, panelCleanup
let devices = [{ deviceRef: "test" }]
let failInstall = false
const handles = new Map()
let mismatchedId = false
const rapp = {
  Dimension: { percent: n => n },
  timers: { setInterval(fn, delay) { assert.equal(delay, 1000); tickPanel = fn; return 1 },
    clearInterval() { tickPanel = undefined }, setTimeout(fn, delay) { return pending = { fn, delay } }, clearTimeout() { pending = undefined } },
  UIWidget: class { viewport = { width: 160, height: 100 } },
  UIScene: class { onCreate() {} },
  Text: "text",
  withUIConfigure(type, [props, children]) {
    if (type === "text") text.push(props.str)
    children?.()
  },
  appContext: {
    isSceneVisible: () => visible,
    runScene(Type, { on }) {
      if (on === "glasses") {
        visible = true
        panelCleanup?.()
        panel = new Type()
        panel.container = { registerSceneCleanup(fn) { panelCleanup = fn } }
        panel.onCreate()
        return
      }
      assert.equal(on, "phone"); scene = new Type()
    },
  },
  state(value) {
    const listeners = new Set()
    return { get: () => value, set(next) { value = next; for (const fn of listeners) fn(next) },
      subscribe(fn) { listeners.add(fn); return () => listeners.delete(fn) } }
  },
  storage: {
    get: async key => saved.get(key) ?? null,
    set: async (key, id) => saved.set(key, id),
    remove: async key => saved.delete(key),
  },
  widgets: {
    list: async () => list, devices: async () => devices,
    describe: async () => ({ small: { width: 160, height: 100 }, standard: { width: 320, height: 100 } }),
    async preview(Type, { deviceRef, size, initialModel }) {
      previews.set(Type.__widgetEntry, initialModel)
      assert.equal(deviceRef, "test")
      assert.equal(size, "small")
      const id = Type.__widgetEntry
      return {
        async install({ schedule, replace }) {
          assert.equal(schedule.intervalMs, 60000)
          if (failInstall) throw { code: "NOT_CONNECTED" }
          if (replace) {
            assert.equal(replace, handles.get(id))
            calls.push(`replace ${id}`)
            if (mismatchedId) return { instanceId: "wrong" }
            return replace
          }
          const entry = { instanceId: id, deviceSync: "pending", localState: "test", taskState: "idle" }
          list.push(entry)
          const handle = { instanceId: id, getStatus: async () => entry }
          handles.set(id, handle)
          return handle
        },
        async dispose() { calls.push(`dispose ${id}`) },
      }
    },
    async refresh(id) { calls.push(`refresh ${id}`) },
    async uninstall(id) { calls.push(`uninstall ${id}`); list.splice(list.findIndex(x => x.instanceId === id), 1) },
  },
}

// Drive the compiled phone and lens scenes without a Widget service or persisted inputs.
export function mountLive(tls, timers, DateType) {
  let phone, lens, visibility, shown = false
  const cleanup = [], logs = [], writes = []
  const unavailable = async () => { throw new Error("not implemented") }
  const host = {
    ...rapp, tls, Buffer, crypto, timers,
    storage: { get: async () => null, set: (...args) => writes.push(args), remove: (...args) => writes.push(args) },
    widgets: { list: unavailable, devices: unavailable },
    appContext: {
      isSceneVisible: () => shown,
      onSceneVisibilityChanged(fn) { visibility = fn; return () => { visibility = undefined } },
      async runScene(Type, { on }) {
        const instance = new Type()
        instance.container = { registerSceneCleanup(fn) { cleanup.push(fn) } }
        if (on === "phone") phone = instance
        else { lens = instance; shown = true }
        instance.onCreate()
      },
    },
  }
  runInNewContext(read("main.js"), { rapp: host, Date: DateType, __appRuntimeMeta: { argv: [] },
    console: { log: (...args) => logs.push(args) } })
  return {
    phone, logs, writes,
    start(pairingText) {
      phone.pairing.set(pairingText)
      assert.ok(phone.pairing.get() === "", "The pairing field must clear immediately")
      return phone.startLive()
    },
    visible(value) { shown = value; visibility?.({ target: "glasses", visible: value }) },
    view() {
      return { status: phone.liveStatus.get(), heading: lens?.heading.get(), aa: lens?.aa.get(),
        temperature: lens?.temperature.get(), pressure: lens?.pressure.get(), sensorTime: lens?.sensorAt.get() }
    },
    close() { for (const fn of cleanup.splice(0).reverse()) fn() },
  }
}

// import tls from "node:tls"; import { runLiveOnce } from "./smoke.mjs"
// await runLiveOnce(tls, pairingText)   // Explicit invocation only, never in the offline suite.
export async function runLiveOnce(tls, pairingText) {
  const app = mountLive(tls, { setTimeout, clearTimeout, setInterval, clearInterval }, Date)
  let guard
  try {
    const result = new Promise((resolve, reject) => {
      guard = setTimeout(() => reject(new Error("No terminal client status")), 5000)
      const status = app.phone.liveStatus, set = status.set
      status.set = value => {
        set(value)
        if (/已同步|后重试|请输入|打开失败/.test(value)) queueMicrotask(() => resolve(app.view()))
      }
    })
    await app.start(pairingText)
    return await result
  } finally { clearTimeout(guard); app.close() }
}

async function testWidgets() {
  const { definitions } = runInNewContext(read(index.bundle) + "\n__rpkWidgets", { rapp, Date: FakeDate })
  for (const id of index.entries) {
    const Type = definitions[id]
    const old = Object.freeze(new Type().previewModel)
    assert.equal(old.count, 0)
    for (const [reason, label] of Object.entries({ initial: "首次", interval: "定时", manual: "手动", reconnect: "重连" })) {
      const next = await new Type().update(old, { reason, now: clock, signal: { aborted: false } })
      assert.equal(next.count, 1)
      text.length = 0
      new Type().build(next)
      assert.equal(text[0], id.includes("#AA") ? "FPS-Agent 模拟" : "SCADA 模拟")
      assert.equal(text[3], `${label} #1`)
    }
    await assert.rejects(() => new Type().update(old, { signal: { aborted: true } }), /已取消/)
  }

  const open = () => runInNewContext(read("main.js"), { rapp, Date: FakeDate, __appRuntimeMeta: { argv: [] } })
  const [aa, scada] = index.entries
  open()
  await scene.run("卸载", "AA")
  await scene.run("卸载", "AA")
  devices = []
  await scene.run("安装", "AA")
  assert.deepEqual(calls, [])
  devices = [{ deviceRef: "test" }]
  failInstall = true
  await scene.run("安装", "AA")
  assert.match(scene.message.get(), /NOT_CONNECTED/)
  failInstall = false
  await Promise.all([scene.run("安装", "AA"), scene.run("安装", "AA")])
  await scene.run("安装", "AA")
  assert.match(scene.aa.get(), /pending/)
  await scene.run("刷新", "AA")
  await scene.run("安装", "SCADA")
  assert.deepEqual(calls, [`dispose ${aa}`, `dispose ${aa}`, `dispose ${scada}`])
  assert.equal(saved.get("probe.AA"), aa)
  assert.equal(saved.get("probe.SCADA"), scada)
  await scene.run("替换", "AA")
  assert.match(scene.message.get(), /需要本卡已保存/)
  for (const item of list) item.deviceSync = "stored"
  devices = [{ deviceRef: "other" }]
  await scene.run("替换", "AA")
  assert.match(scene.message.get(), /同一眼镜/)
  devices = [{ deviceRef: "test" }]
  assert.equal(calls.length, 3)
  const oldGeneration = saved.get("cards.generation.AA")
  clock++
  failInstall = true
  await scene.run("替换", "AA")
  assert.equal(saved.get("cards.generation.AA"), oldGeneration)
  assert.deepEqual(calls.splice(3), [`dispose ${aa}`])
  failInstall = false
  await scene.run("替换", "AA")
  assert.match(scene.message.get(), /原实例保留.*stored/)
  assert.equal(saved.get("cards.generation.AA"), clock)
  assert.equal(saved.get("probe.AA"), aa)
  assert.deepEqual(calls.splice(3), [`replace ${aa}`, `dispose ${aa}`])
  mismatchedId = true
  await scene.run("替换", "SCADA")
  assert.match(scene.message.get(), /实例与原卡不符/)
  assert.equal(saved.get("probe.SCADA"), scada)
  assert.deepEqual(calls.splice(3), [`replace ${scada}`, `dispose ${scada}`])
  assert.deepEqual(list.map(x => x.instanceId), ["unknown", aa, scada])
  mismatchedId = false
  clock = oldGeneration
  open()
  await scene.run("替换", "AA")
  assert.match(scene.message.get(), /本次在同一眼镜/)
  assert.equal(calls.length, 3)
  await scene.run("刷新", "SCADA")
  assert.match(scene.scada.get(), /stored/)

  // Same timestamp and measurements as SCADATests.dualCardSnapshotUsesNearCaptureTimeAndRawUnits.
  const sample = "C586/1|1700000000125|running|1700000002750|2345|101325"
  const key = "cards.input.v1"
  const originalCalls = calls.length
  const originalGet = rapp.storage.get
  for (const invalid of [sample + "|extra", sample.replace("running", "constructor"),
      sample.replace("running", "pending"), sample.replace("2345", "02345"),
      sample.replace("101325", "120001"), sample.replace("2345", "-4001"),
      sample.replace("1700000002750", "1700000004001"), "C586/1|0|none|0|0|0"]) {
    scene.input.set(invalid)
    await scene.run("导入")
    assert.equal(scene.input.get(), "")
    assert.match(scene.message.get(), /格式错误/)
    assert.equal(saved.has(key), false)
  }
  assert.equal(calls.length, originalCalls)
  scene.input.set(sample)
  await scene.run("导入")
  assert.deepEqual(calls.splice(originalCalls), [`refresh ${scada}`, `refresh ${aa}`])
  assert.equal(saved.get(key), sample)
  assert.match(scene.source.get(), /执行中/)
  assert.match(scene.source.get(), /23.45 °C 101.33 kPa/)
  assert.equal(pending.delay, 8750)
  const update = async (id, now, reason = "manual", old = previews.get(id)) => {
    clock = now
    const card = new definitions[id]()
    const next = await card.update(Object.freeze(old), { reason, now, signal: { aborted: false } })
    text.length = 0
    card.build(next)
    return next
  }
  const start = clock
  let result = await update(aa, start)
  assert.equal(text[1], "执行中")
  await update(scada, start + 8749)
  assert.deepEqual(text.slice(1, 3), ["23.45 °C", "101.33 kPa"])
  assert.match(text[0], /快照/)
  clock++
  pending.fn()
  assert.match(scene.source.get(), /SCADA 已过期/)
  assert.doesNotMatch(scene.source.get(), /23.45/)
  await update(scada, clock)
  assert.equal(text[1], "已过期")
  await update(aa, 1700000090124)
  assert.equal(text[1], "执行中")
  await update(aa, 1700000090125)
  assert.equal(text[1], "已过期")
  pending.fn()
  assert.doesNotMatch(scene.source.get(), /执行中/)
  rapp.storage.get = async () => { throw new Error("unavailable") }
  await update(scada, clock)
  assert.equal(text[1], "不可用")
  rapp.storage.get = originalGet
  for (let i = 1; i <= 12; i++) result = await update(aa, start + 60000 * i, "interval", result)
  result = await update(aa, clock + 1000, "reconnect", result)
  assert.equal(result.ticks.length, 8)
  assert.equal(result.count, 14)
  assert.equal(saved.get("cards.ticks.AA").reading, undefined)
  await scene.run("查询")
  assert.match(scene.aa.get(), /定时间隔 60.0 秒/)
  assert.match(scene.aa.get(), /重连/)
  const generation = saved.get("cards.generation.AA")
  saved.set("cards.generation.AA", generation + 1)
  await scene.run("查询")
  assert.match(scene.aa.get(), /暂无本次安装/)
  saved.set("cards.generation.AA", generation)
  await scene.run("清除")
  assert.equal(saved.has(key), false)
  assert.deepEqual(calls.splice(originalCalls), [`refresh ${scada}`, `refresh ${aa}`])
  await update(scada, clock)
  assert.equal(text[0], "SCADA 模拟")
  const savedApi = { ...rapp.widgets }
  rapp.widgets.list = async () => { throw { code: -1, message: "sensitive" } }
  await scene.run("镜片")
  assert.match(scene.hardware.get(), /镜片场景可见.*单格 160×100/)
  assert.match(scene.message.get(), /list.*-1/)
  assert.doesNotMatch(scene.message.get(), /sensitive/)
  rapp.widgets.list = savedApi.list
  rapp.widgets.devices = async () => { throw { code: -1, data: { code: "NOT_READY" } } }
  await scene.run("查询")
  assert.match(scene.hardware.get(), /devices -1 .*NOT_READY/)
  assert.match(scene.message.get(), /list 3/)
  rapp.widgets.devices = savedApi.devices
  rapp.widgets.describe = async () => { throw { code: -2 } }
  await scene.run("查询")
  assert.match(scene.hardware.get(), /describe -2/)
  assert.match(scene.scada.get(), /stored/)
  rapp.widgets.describe = savedApi.describe

  await scene.run("卸载", "AA")
  await scene.run("卸载", "SCADA")
  assert.equal(calls.length, 4)
  await scene.run("卸载", "SCADA")
  assert.deepEqual(calls.slice(3), [`refresh ${scada}`, `uninstall ${scada}`])
  assert.deepEqual(list.map(x => x.instanceId), ["unknown", aa])
  assert.equal(saved.has("probe.SCADA"), false)
  assert.equal(saved.get("probe.AA"), aa)

  // A foreground Scene must remain usable even with both Widget calls unavailable.
  const callDevices = rapp.widgets.devices
  const callList = rapp.widgets.list
  rapp.widgets.devices = async () => { throw { code: -1 } }
  rapp.widgets.list = async () => { throw { code: -1, message: "not implemented: confidential" } }
  visible = false
  await scene.run("镜片")
  assert.match(scene.hardware.get(), /可见.*devices -1/)
  assert.match(scene.message.get(), /list.*-1.*提示未实现/)
  assert.doesNotMatch(scene.message.get(), /confidential/)
  assert.match(panel.heading.get(), /前台模拟/)
  assert.equal(panel.aa.get(), "0%")
  clock += 5000
  tickPanel()
  assert.equal(panel.aa.get(), "10%")
  assert.equal(panel.temperature.get(), "22.1 °C")
  const sampleTime = clock
  scene.input.set(`C586/1|${clock}|running|${clock}|2345|101325`)
  await scene.run("导入")
  assert.match(scene.message.get(), /已保存快照/)
  assert.equal(panel.aa.get(), "执行中")
  assert.equal(panel.temperature.get(), "23.45 °C")
  assert.equal(panel.pressure.get(), "101.33 kPa")
  clock = sampleTime + 10000
  tickPanel()
  assert.equal(panel.temperature.get(), "已过期")
  assert.equal(panel.pressure.get(), "待采样")
  assert.equal(panel.aa.get(), "执行中")
  clock = sampleTime + 90000
  tickPanel()
  assert.equal(panel.aa.get(), "已过期")
  await scene.run("清除")
  assert.match(panel.heading.get(), /前台模拟/)
  panelCleanup()
  assert.equal(tickPanel, undefined)
  rapp.widgets.devices = callDevices
  rapp.widgets.list = callList
}

async function testLive() {
  const alarms = new Set(), intervals = new Set(), sockets = []
  const timers = {
    setTimeout(fn, delay) { const job = { fn, delay }; alarms.add(job); return job },
    clearTimeout(job) { alarms.delete(job) },
    setInterval(fn) { intervals.add(fn); return fn },
    clearInterval(fn) { intervals.delete(fn) },
  }
  function alarm(delay) {
    assert.equal(alarms.size, 1)
    const [job] = alarms
    assert.equal(job.delay, delay)
    return job
  }
  function advance(delay) {
    const job = alarm(delay)
    alarms.delete(job)
    clock += delay
    job.fn()
  }
  class Socket extends EventEmitter {
    constructor(options) { super(); this.options = options; sockets.push(this) }
    write(bytes) { this.query = Buffer.from(bytes).toString("latin1"); return true }
    destroy() { this.closed = true }
    feed(str) { for (const b of Buffer.from(str)) this.emit("data", Uint8Array.of(b)) }
    handshake(authorized = true) { this.authorized = authorized; this.emit("secureConnect") }
  }
  const tls = { connect: options => new Socket(options) }
  const code = "a9".repeat(16), server = "04".repeat(16)
  // Use a public offline DER fixture. No private key or network connection is required.
  const cert = rootCertificates.map(pem => new crypto.X509Certificate(pem))
    .find(x => x.raw.length < 600 && x.raw.length % 3 !== 0)
  const encoded = cert.raw.toString("base64")
  const prefix = `C586T1|${code}|`, pairingText = prefix + encoded
  const nonces = new Set()
  const sign = msg => crypto.createHmac("sha256", Buffer.from(code, "utf8")).update(msg).digest("hex")
  const sample = () => `C586/1|${clock}|running|${clock}|2345|101325`
  const empty = "C586/1|0|none|0|0|0"
  const current = () => sockets.at(-1)
  function response(raw = sample()) {
    const socket = current()
    assert.equal(socket.options.host, "127.0.0.1")
    assert.equal(socket.options.port, 8443)
    assert.equal(socket.options.rejectUnauthorized, true)
    assert.equal(socket.options.ca, cert.toString().trimEnd() + "\n")
    socket.handshake()
    socket.feed(`C586N|${server}\n`)
    const [, client] = /^C586Q\|([0-9a-f]{32})\|[0-9a-f]{64}\n$/.exec(socket.query)
    assert.equal(nonces.has(client), false)
    nonces.add(client)
    assert.equal(socket.query, `C586Q|${client}|${sign(`Q|${server}|${client}`)}\n`)
    return `C586R|${sign(`R|${server}|${client}|${raw}`)}|${raw}\n`
  }
  const app = mountLive(tls, timers, FakeDate)
  const { phone, view } = app
  const write = `C586W1|54321|${code}|${encoded}`
  const isolated = mountLive(tls, timers, FakeDate)
  const paste = (value, status) => {
    const attempts = sockets.length
    isolated.phone.pairing.set(value)
    assert.equal(isolated.phone.pairing.get(), "")
    assert.equal(isolated.view().status, status)
    assert.equal(sockets.length, attempts)
  }
  await isolated.start(write)
  current().handshake()
  current().feed(`${server}\nR3OK|1\n`)
  assert.equal(isolated.view().status, "手机已接收 1/2")
  const queuedSecond = alarm(500)
  paste(write, "写入码已就绪，尚未发送")
  assert.equal(alarms.size, 0)
  queuedSecond.fn()
  assert.equal(sockets.length, 1)
  await isolated.phone.startLive()
  current().handshake()
  current().feed(`${server}\nR3OK|1\n`)
  advance(500)
  current().handshake()
  current().feed(`${server}\nR3OK|2\n`)
  assert.equal(isolated.view().status, "手机已接收 2/2，未发送至眼镜")
  paste(write, "写入码已就绪，尚未发送")
  paste("bad", "配对格式错误，尚未启动")
  paste(pairingText, "只读配对已就绪，尚未启动")
  await isolated.phone.startLive()
  const prior = current()
  paste(write, "写入码已就绪，尚未发送")
  assert.ok(prior.closed)
  prior.emit("error", new Error("ignored"))
  assert.equal(isolated.view().status, "写入码已就绪，尚未发送")
  isolated.close()
  assert.equal(alarms.size + intervals.size, 0)
  sockets.length = 0

  for (const invalid of [code, pairingText.replace(code, code.toUpperCase()), pairingText.replace("T1", "T2"),
    pairingText.slice(0, -1), pairingText + "\n", pairingText + "|", prefix, prefix + "A".repeat(1564),
    prefix + "!" + encoded.slice(1), prefix + "AAAA", prefix + encoded.slice(0, 32),
    prefix + Buffer.concat([cert.raw, cert.raw]).toString("base64"), prefix + "AA==AA=="]) {
    await app.start(invalid)
    assert.equal(phone.pairing.get(), "")
    assert.match(view().status, /请输入/)
    assert.equal(sockets.length, 0)
  }
  await app.start(pairingText)
  assert.equal(phone.pairing.get(), "")
  assert.match(view().heading, /自动同步/)
  assert.equal(view().aa, "不可用")
  assert.equal(sockets.length, 1)
  alarm(4000)
  clock += 250
  const first = response()
  current().feed(first)
  assert.equal(current().closed, true)
  assert.match(view().status, /已同步/)
  assert.equal(view().aa, "执行中")
  assert.equal(view().temperature, "23.45 °C")
  assert.equal(view().pressure, "101.33 kPa")
  await phone.run("查询")
  assert.match(phone.message.get(), /list/)
  assert.equal(view().aa, "执行中")
  advance(1750)
  assert.equal(sockets.length, 2)
  response()
  current().feed(first) // A valid signature from an older exchange must fail.
  assert.match(view().status, /签名无效/)
  assert.equal(view().aa, "不可用")
  assert.equal(view().temperature, "不可用")
  advance(2000)
  current().feed(response().slice(0, -1))
  current().emit("end")
  assert.match(view().status, /断流/)
  advance(4000)
  current().handshake()
  current().feed(`C586N|${server}\n`)
  const count = sockets.length
  advance(4000)
  assert.equal(sockets.length, count)
  assert.match(view().status, /超时/)
  advance(8000)
  current().handshake()
  current().feed("C586E\n")
  assert.match(view().status, /配对无效/)
  for (const invalid of ["C586N|" + "0".repeat(39), `C586N|${server}\r\n`, "é", "C586E\nextra"]) {
    advance(16000)
    current().handshake()
    current().emit("data", Buffer.from(invalid))
    assert.match(view().status, /格式错误/)
  }
  advance(16000)
  current().feed(response(sample() + "|extra"))
  assert.match(view().status, /格式错误/)
  advance(16000)
  current().emit("error", { code, message: pairingText })
  assert.match(view().status, /连接失败/)
  assert.ok(!view().status.includes(code))
  advance(16000)
  current().feed(response(empty))
  assert.equal(view().aa, "无数据")
  assert.equal(view().temperature, "无数据")
  advance(2000)
  current().feed(response(`C586/1|${clock - 89999}|running|${clock - 9999}|2345|101325`))
  assert.equal(view().aa, "执行中")
  assert.equal(view().temperature, "23.45 °C")
  clock++
  for (const tick of intervals) tick()
  assert.equal(view().aa, "已过期")
  assert.equal(view().temperature, "已过期")
  advance(2000)
  current().feed(response())
  clock += 30000 // Suspended without visibility notifications.
  for (const tick of intervals) tick()
  assert.equal(view().aa, "不可用")
  advance(2000)
  const stale = response()
  clock += 4000 // Socket delivers before an overdue timer runs.
  current().emit("data", Buffer.from(stale))
  assert.match(view().status, /超时/)
  advance(2000)
  current().feed(response())
  app.visible(false)
  assert.equal(view().aa, "不可用")
  assert.equal(alarms.size, 0)
  app.visible(true)
  const late = current().listeners("data")[0], line = response()
  app.visible(false)
  assert.equal(current().closed, true)
  app.visible(true)
  late(Buffer.from(line))
  assert.equal(view().aa, "不可用")
  current().feed(response())
  const queued = alarm(2000)
  phone.stopLive()
  queued.fn()
  assert.equal(alarms.size, 0)
  assert.match(view().heading, /前台模拟/)
  await app.start(pairingText)
  const stopped = current().listeners("data")[0], final = response(), last = sockets.length
  phone.stopLive()
  app.visible(false)
  app.visible(true)
  stopped(Buffer.from(final))
  assert.equal(sockets.length, last)
  assert.equal(alarms.size, 0)
  assert.match(view().status, /已停止/)
  await app.start(pairingText)
  app.close()
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(alarms.size + intervals.size, 0)
  assert.ok(sockets.every(s => s.closed && s.eventNames().every(name => name === "error")))
  assert.deepEqual(app.writes, [])
  assert.ok(!JSON.stringify(app.logs).includes(code))
  assert.ok(!JSON.stringify(app.logs).includes(encoded))

  const waiting = mountLive(tls, timers, FakeDate)
  await waiting.start(pairingText)
  advance(4000)
  assert.match(waiting.view().status, /TLS 握手超时/)
  assert.ok(current().closed)
  current().handshake()
  current().emit("error", new Error(pairingText))
  waiting.close()
  assert.equal(alarms.size + intervals.size, 0)

  const simulate = fn => runLiveOnce({ connect(options) {
    const socket = new Socket(options)
    queueMicrotask(() => fn(socket))
    return socket
  } }, pairingText)
  const rejected = await simulate(s => s.emit("error", { code: "PERMISSION_DENIED", message: pairingText }))
  assert.match(rejected.status, /TLS PERMISSION_DENIED/)
  assert.ok(!JSON.stringify(rejected).includes(code))
  for (const setup of [s => { s.authorized = true }, s => s.handshake(false), s => s.handshake(null),
    s => { s.handshake(); s.authorized = false }]) {
    const blocked = await simulate(s => { setup(s); s.feed(`C586N|${server}\n`) })
    assert.match(blocked.status, /TLS 验证失败/)
    assert.equal(current().query, undefined)
    assert.ok(current().closed)
  }
  const accepted = await simulate(s => s.feed(response(empty)))
  assert.match(accepted.status, /已同步/)
  assert.equal(accepted.aa, "无数据")
}

if (import.meta.main) {
  await testWidgets()
  await testLive()
  console.log("Widget probe offline smoke passed")
}
