import { appContext, Button, Card, Column, Dimension, Row, Scroll, Space, Text, TextField, UIScene, state, storage, timers, widgets,
  type Size, type UI, type WidgetInstallation, type WidgetStatus } from "rapp"
import { AAWidget, ScadaWidget, initialModel, parseSnapshot, snapshotKey, timing, timeLabel, type Kind } from "./widgets"
import { LiveSync, parsePairing, type Pairing, WriteTest, parseWritePairing, type WritePair } from "./live"

const full = Dimension.percent(1)
const kinds: Kind[] = ["AA", "SCADA"]
const cardName = (kind: Kind) => kind === "AA" ? "FPS-Agent" : kind
type Action = "安装" | "替换" | "刷新" | "卸载" | "查询" | "镜片" | "导入" | "清除"
type OwnedWidget = { deviceRef: string, handle: WidgetInstallation }
class Notice extends Error {}

function failure(error: unknown): string {
  if (error instanceof Notice) return error.message
  const e = error as { code?: unknown, data?: unknown } | null
  const label = (value: unknown) => {
    if (typeof value === "number" && Number.isInteger(value) && Math.abs(value) < 100000) return String(value)
    return ["NOT_CONNECTED", "NOT_READY", "UNSUPPORTED", "METHOD_NOT_FOUND", "CAPABILITY_UNSUPPORTED",
      "PERMISSION_DENIED", "TIMEOUT", "UI_NOT_DISPLAYED", "NOT_IMPLEMENTED", "HOST_ERROR", "BUSY",
      "WIDGET_UNSUPPORTED", "DEVICE_NOT_CONNECTED"].find(code => code === value)
  }
  let data = e?.data
  if (typeof data === "string" && data.length <= 4096) {
    try { data = JSON.parse(data) } catch { /* No unfiltered error text in diagnostics. */ }
  }
  const inner = label((data as { code?: unknown } | null)?.code) ?? label(data)
  const outer = label(e?.code) ?? (error instanceof TypeError ? "接口不可用" : "未识别错误")
  if (inner) return `${outer} / ${inner}`
  // Only expose categories of platform messages, never their raw content.
  const messages = [(e as { message?: unknown })?.message, data, (data as { message?: unknown })?.message]
  for (const text of messages) {
    if (typeof text !== "string" || text.length > 4096) continue
    if (/not implemented|unimplemented|missingplugin|no implementation|unknown method|method not found|未实现|方法不存在/i.test(text)) return `${outer} / 提示未实现`
    if (/not supported|unsupported|不支持/i.test(text)) return `${outer} / 提示不支持`
    if (/not connected|disconnected|未连接|已断开/i.test(text)) return `${outer} / 提示未连接`
    if (/permission|not authorized|权限|授权/i.test(text)) return `${outer} / 提示权限`
    if (/not ready|未就绪/i.test(text)) return `${outer} / 提示未就绪`
    if (/timeout|timed out|超时/i.test(text)) return `${outer} / 提示超时`
    if (/not found|找不到|不存在/i.test(text)) return `${outer} / 提示未找到`
    if (/invalid argument|invalid param|参数/i.test(text)) return `${outer} / 提示参数`
  }
  return outer
}

function describe(status: WidgetStatus): string {
  const last = status.lastSuccessAt == null ? "暂无" : timeLabel(status.lastSuccessAt)
  return `${status.deviceSync} · ${status.taskState} · 成功 ${last}`
}

// This is a foreground Scene, independent of the desktop Widget scheduler.
let visiblePanel: LensCheck | undefined
let sharedInput: string | null = ""
let foreground: LiveSync | undefined

function lensVisible(): boolean {
  try { return appContext.isSceneVisible?.("glasses") ?? !!visiblePanel }
  catch { return !!visiblePanel }
}

class LensCheck extends UIScene {
  private readonly heading = state("")
  private readonly aa = state("")
  private readonly aaAt = state("")
  private readonly temperature = state("")
  private readonly pressure = state("")
  private readonly sensorAt = state("")
  private readonly started = Date.now()

  protected override onCreate(): void {
    super.onCreate()
    visiblePanel = this
    foreground?.setVisible(lensVisible())
    this.paint()
    const timer = timers.setInterval(() => this.paint(), 1000)
    this.container.registerSceneCleanup(() => {
      timers.clearInterval(timer)
      if (visiblePanel === this) {
        visiblePanel = undefined
        foreground?.setVisible(false)
      }
    })
  }

  paint(): void {
    const now = Date.now()
    const raw = foreground ? foreground.snapshot(now) : sharedInput
    const demo = raw === null
    const data = demo ? undefined : parseSnapshot(raw, now)
    const waiting = foreground ? "待同步" : "待导入"
    const tick = Math.floor(Math.max(0, now - this.started) / 5000)
    this.heading.set(`CHEATER   /   ${foreground ? "自动同步" : demo ? "前台模拟" : "手动快照"}     ${timeLabel(now)}`)
    this.aa.set(demo ? `${tick % 11 * 10}%` : data?.AA.value ?? "不可用")
    this.aaAt.set(demo ? "模拟进度" : data?.AA.detail ?? waiting)
    this.temperature.set(demo ? `${(22 + tick % 20 / 10).toFixed(1)} °C` : data?.SCADA.value ?? "不可用")
    this.pressure.set(demo ? "模拟温度" : data?.SCADA.detail ?? waiting)
    this.sensorAt.set(demo ? "" : data?.sensorTime ?? "")
  }

  protected override buildContent(): UI {
    const half = Dimension.percent(0.5)
    const accent = 0x90efce, white = 0xffffff
    return Column({ align: "center", justify: "center" }, [
      Text({ str: this.heading }).style({ fontSize: 20, textColor: accent }),
      Space(12),
      Row({ align: "start" }, [
        Column({ align: "center" }, [
          Text({ str: "FPS-Agent工作台" }).style({ fontSize: 22, textColor: accent }),
          Text({ str: this.aa }).style({ fontSize: 32, textColor: white }),
          Text({ str: this.aaAt }).style({ fontSize: 21, textColor: white }),
        ]).style({ width: half }),
        Column({ align: "center" }, [
          Text({ str: "SCADA" }).style({ fontSize: 22, textColor: accent }),
          Text({ str: this.temperature }).style({ fontSize: 32, textColor: white }),
          Text({ str: this.pressure }).style({ fontSize: 21, textColor: white }),
          Text({ str: this.sensorAt }).style({ fontSize: 19, textColor: accent }),
        ]).style({ width: half }),
      ]).style({ width: full }),
    ]).style({ width: full, height: full, backgroundColor: 0x000000 })
  }
}

class ProbeScene extends UIScene {
  private readonly line = state(296)
  private readonly button = state(92)
  private readonly busy = state(false)
  private readonly message = state("读取本机记录…")
  private readonly hardware = state("待检测")
  private readonly source = state("待查询")
  private readonly input = state("")
  private readonly pairing = state("")
  private pendingPairing?: Pairing
  private pendingWrite?: WritePair
  private writer?: WriteTest
  private readonly pairingStatus = state("粘贴 586 TLS 配对文本，仅本次有效")
  private readonly liveStatus = state("自动同步已停止 · 使用手动快照或模拟")
  private live?: LiveSync
  private readonly aa = state("未查询")
  private readonly scada = state("未查询")
  private readonly ids: Record<Kind, string> = { AA: "", SCADA: "" }
  private readonly owned: Partial<Record<Kind, OwnedWidget>> = {}
  private confirmation?: { id: string, until: number }
  private recheck = false
  private closed = false
  private expiry?: ReturnType<typeof timers.setTimeout>

  protected override onCreate(): void {
    super.onCreate()
    this.container.registerSceneCleanup(() => {
      this.closed = true
      timers.clearTimeout(this.expiry)
      this.stopLive()
    })
    this.container.registerSceneCleanup(this.pairing.subscribe(text => {
      if (!text || this.closed) return
      // A new paste is a new attempt. Invalidate callbacks and any previous receipt immediately.
      this.stopLive()
      this.pendingWrite = parseWritePairing(text)
      this.pendingPairing = parsePairing(text)
      if (this.pendingWrite) {
        this.pairingStatus.set("已接收写入码，点启动发送两条模拟数据")
        this.liveStatus.set("写入码已就绪，尚未发送")
        return
      }
      this.pairingStatus.set(this.pendingPairing ? "已接收 TLS 配对文本，请启动同步" : "配对格式错误，请重新粘贴完整文本")
      this.liveStatus.set(this.pendingPairing ? "只读配对已就绪，尚未启动" : "配对格式错误，尚未启动")
    }))
    if (typeof appContext.onSceneVisibilityChanged === "function") {
      const off = appContext.onSceneVisibilityChanged(({ target, visible }) => {
        if (target !== "glasses" || this.closed) return
        this.live?.setVisible(visible && !!visiblePanel)
        console.log("C586 visibility", Date.now(), visible)
        if (!visible) { this.hardware.set("镜片场景不可见，待复查"); return }
        if (this.busy.get()) this.recheck = true
        else void this.run("查询")
      })
      this.container.registerSceneCleanup(off)
    }
    void this.run("查询")
  }

  private async startLive(): Promise<void> {
    if (this.closed) return
    const pairing = this.pendingPairing, write = this.pendingWrite
    this.stopLive()
    if (write) {
      const test = this.writer = new WriteTest(status => {
        if (!this.closed && this.writer === test) this.liveStatus.set(status)
      })
      test.start(write)
      return
    }
    if (!pairing) {
      this.liveStatus.set("自动同步已停止 · 请输入完整 TLS 配对文本")
      return
    }
    const live = new LiveSync(pairing, status => {
      if (this.live !== live || this.closed) return
      this.liveStatus.set(`自动同步 · ${status}`)
      visiblePanel?.paint()
    })
    foreground?.stop()
    foreground = this.live = live
    this.liveStatus.set("自动同步 · 等待镜片可见")
    visiblePanel?.paint()
    try {
      if (!visiblePanel || !lensVisible()) await appContext.runScene(LensCheck, { on: "glasses" })
      if (this.live === live) live.setVisible(!!visiblePanel && lensVisible())
    } catch {
      if (this.live !== live) return
      this.stopLive()
      this.liveStatus.set("自动同步已停止 · 镜片打开失败")
    }
  }

  private stopLive(): void {
    this.pairing.set("")
    this.pendingPairing = undefined
    this.pendingWrite = undefined
    this.writer?.stop()
    this.writer = undefined
    if (!this.closed) this.pairingStatus.set("粘贴 586 TLS 配对文本，仅本次有效")
    this.live?.stop()
    if (foreground === this.live) foreground = undefined
    this.live = undefined
    if (!this.closed) this.liveStatus.set("自动同步已停止 · 使用手动快照或模拟")
    visiblePanel?.paint()
  }

  protected override onResize(size: Size): void {
    super.onResize(size)
    this.line.set(size.width - 64)
    this.button.set(Math.floor((size.width - 80) / 3))
  }

  // A failed list call must not mask the result of devices or describe.
  private async inspectDevice(): Promise<void> {
    let visible: boolean | undefined
    try { visible = appContext.isSceneVisible?.("glasses") } catch { /* Query the Widget API independently. */ }
    const lines = [visible == null ? "场景未知" : visible ? "镜片场景可见" : "镜片场景不可见"]
    let phase = "devices"
    try {
      const devices = await widgets.devices()
      lines.push(`devices ${devices.length}`)
      if (devices.length === 1) {
        phase = "describe"
        const { small, standard } = await widgets.describe(devices[0].deviceRef)
        lines.push(`单格 ${small.width}×${small.height} · 双格 ${standard.width}×${standard.height}`)
      }
    } catch (error) { lines.push(`${phase} ${failure(error)}`) }
    this.hardware.set(lines.join(" · "))
    console.log("C586 device", Date.now(), this.hardware.get())
  }

  private async readStatus(): Promise<WidgetStatus[]> {
    const list = await widgets.list()
    console.log("C586 list", Date.now(), list.length)
    for (const kind of kinds) {
      const saved = await storage.get<string>(`probe.${kind}`).catch(() => { throw new Notice("列表可用，本地记录读取失败") })
      const id = this.ids[kind] || (typeof saved === "string" ? saved : "")
      const match = list.find(entry => entry.instanceId === id)
      this.ids[kind] = match && match.deviceSync !== "retired" ? id : ""
      if (this.owned[kind]?.handle.instanceId !== this.ids[kind]) delete this.owned[kind]
      let text = match ? describe(match) : "无已登记实例"
      if (this.ids[kind]) {
        console.log("C586 sync", kind, Date.now(), match!.deviceSync, match!.taskState)
        const generation = await storage.get<number>(`cards.generation.${kind}`)
        const record = await storage.get<ReturnType<typeof initialModel>>(`cards.ticks.${kind}`)
        text += "\n" + timing(record, generation ?? 0)
        if (record && generation && record.generation === generation && Array.isArray(record.ticks)) {
          for (const t of record.ticks.slice(-8)) {
            if (Number.isSafeInteger(t?.at) && ["initial", "manual", "reconnect", "interval"].includes(t.reason))
              console.log("C586 tick", kind, generation, t.at, t.reason)
          }
        }
      }
      if (kind === "AA") this.aa.set(text)
      else this.scada.set(text)
    }
    return list
  }

  private async readSource(): Promise<void> {
    timers.clearTimeout(this.expiry)
    sharedInput = ""
    this.source.set("快照读取中")
    let raw: string | null
    try { raw = await storage.get<string>(snapshotKey) }
    catch { this.source.set("本地快照不可用"); visiblePanel?.paint(); return }
    if (this.closed) return
    sharedInput = raw ?? null
    visiblePanel?.paint()
    if (raw == null) { this.source.set("模拟模式 · 本地测试数据"); return }
    this.showSource(raw)
  }

  private showSource(raw: string) {
    if (this.closed) return
    const data = parseSnapshot(raw, Date.now())
    if (!data || (!data.freshAA && !data.freshSCADA)) {
      this.source.set("快照不可用或已过期，请重新导入")
      return
    }
    this.expiry = timers.setTimeout(() => this.showSource(raw), Math.max(1, data.nextExpiry - Date.now()))
    this.source.set(`快照 · FPS-Agent ${data.AA.value} ${data.AA.detail}\nSCADA ${data.SCADA.value} ${data.SCADA.detail} ${data.sensorTime}`)
  }

  private async install(kind: Kind, replacing = false): Promise<void> {
    const devices = await widgets.devices()
    if (devices.length !== 1) throw new Notice("请只连接一台支持 Widget 的设备")
    const deviceRef = devices[0].deviceRef
    const owner = replacing ? this.owned[kind] : undefined
    if (replacing && (!owner || owner.handle.instanceId !== this.ids[kind] || owner.deviceRef !== deviceRef)) {
      throw new Notice("只能替换本次在同一眼镜安装的卡片")
    }
    const type = kind === "AA" ? AAWidget : ScadaWidget
    const raw = await storage.get<string>(snapshotKey)
    const generation = Date.now()
    const preview = await widgets.preview(type, { deviceRef, size: "small",
      initialModel: initialModel(generation, kind, raw) })
    try {
      const schedule = { intervalMs: 60000 }
      const installed = await preview.install(owner ? { schedule, replace: owner.handle } : { schedule })
      if (owner && installed.instanceId !== owner.handle.instanceId) {
        delete this.owned[kind]
        throw new Notice("返回实例与原卡不符，已停止替换，请核对设备")
      }
      this.owned[kind] = { deviceRef, handle: installed }
      this.ids[kind] = installed.instanceId
      await storage.set(`probe.${kind}`, installed.instanceId)
      await storage.set(`cards.generation.${kind}`, generation)
      const status = await installed.getStatus()
      if (kind === "AA") this.aa.set(describe(status))
      else this.scada.set(describe(status))
    } finally {
      await preview.dispose()
    }
  }

  private async refresh(kind: Kind) {
    const started = Date.now()
    await widgets.refresh(this.ids[kind])
    const duration = Date.now() - started
    console.log("C586 request", kind, started, duration)
    return `${cardName(kind)} 请求返回 ${duration} ms`
  }

  private async run(action: Action, kind?: Kind): Promise<void> {
    if (this.busy.get() || this.closed) return
    this.busy.set(true)
    const previous = this.confirmation
    this.confirmation = undefined
    this.message.set(`${kind ? cardName(kind) : ""} ${action}中…`)
    let phase: string = action
    try {
      let lens = ""
      if (action === "镜片") {
        try { if (!appContext.isSceneVisible?.("glasses")) await appContext.runScene(LensCheck, { on: "glasses" }) }
        catch (error) { lens = `镜片 ${failure(error)} · ` }
      }
      if (action === "查询" || action === "镜片") await this.inspectDevice()
      if (action === "导入") {
        const raw = this.input.get().trim()
        this.input.set("")
        const data = parseSnapshot(raw, Date.now())
        if (!data || !(data.freshAA || data.freshSCADA)) throw new Notice("格式错误或快照已失效")
        await storage.set(snapshotKey, raw)
      }
      if (action === "清除") {
        this.input.set("")
        await storage.remove(snapshotKey)
      }
      phase = "读取快照"
      await this.readSource()
      phase = lens + "list"
      const list = await this.readStatus()
      if (!kind) {
        if (action === "导入" || action === "清除") {
          const outcomes: string[] = []
          for (const k of ["SCADA", "AA"] as const) {
            if (!this.ids[k] || !list.some(e => e.instanceId === this.ids[k] && e.deviceSync === "stored")) continue
            try { outcomes.push(await this.refresh(k)) }
            catch (error) { outcomes.push(`${cardName(k)} 刷新失败 ${failure(error)}`) }
          }
          this.message.set(outcomes.join(" · ") || "本机已更新，暂无可刷新的已保存卡片")
        } else this.message.set(`${lens}list ${list.length} · stored 表示已保存，首页需目视核对`)
        return
      }
      phase = `${cardName(kind)} ${action}`
      const id = this.ids[kind]
      if (action === "安装") {
        if (id) throw new Notice("已有记录，请先查看状态")
        await this.install(kind)
        this.message.set(`${cardName(kind)} 已登记，请核对设备保存状态。`)
        return
      }
      const current = list.find(entry => entry.instanceId === id)
      if (!id || current?.deviceSync !== "stored") throw new Notice("需要本卡已保存的实例")
      if (action === "替换") {
        await this.install(kind, true)
        phase = "操作后回读"
        const after = await this.readStatus()
        const updated = after.find(entry => entry.instanceId === id)
        if (!updated || updated.deviceSync === "retired") throw new Notice("未核实原卡实例，请检查设备")
        this.message.set(`${cardName(kind)} 原实例保留 · ${updated.deviceSync} · 请核对首页与首次回调`)
        return
      }
      let result = `${cardName(kind)} 卸载请求已提交`
      if (action === "刷新") {
        result = await this.refresh(kind)
      } else if (action === "卸载") {
        if (previous?.id !== id || Date.now() > previous.until) {
          this.confirmation = { id, until: Date.now() + 10000 }
          this.message.set(`10 秒内再次点 ${cardName(kind)} 的卸载按钮确认。`)
          return
        }
        await widgets.uninstall(id)
        delete this.owned[kind]
        this.ids[kind] = ""
        await storage.remove(`probe.${kind}`)
        await storage.remove(`cards.generation.${kind}`)
        await storage.remove(`cards.ticks.${kind}`)
      }
      phase = "操作后回读"
      await this.readStatus()
      this.message.set(`${result}，请核对回调与镜片。`)
    } catch (error) {
      if (phase.includes("list") || phase === "操作后回读") {
        this.aa.set("状态未核实"); this.scada.set("状态未核实")
      }
      const saved = action === "导入" && phase === "list" ? "已保存快照 · " : ""
      this.message.set(`${saved}${phase} · ${failure(error)}`)
      console.log("C586 error", Date.now(), this.message.get())
    } finally {
      this.busy.set(false)
      if (this.recheck && !this.closed) {
        this.recheck = false
        void this.run("查询")
      }
    }
  }

  private controls(kind: Kind): UI {
    return Card({ padding: 16 }, [
      Text({ str: kind === "AA" ? "FPS-Agent工作台" : kind }).design({ typography: "h2" }),
      Space(8),
      Text({ str: kind === "AA" ? this.aa : this.scada }).style({ width: this.line, height: 92, fontSize: 14, textColor: 0xd6e4e0 }),
      Space(16),
      Row({}, [
        Button({ label: "安装", disabled: this.busy }).design({ kind: "primary" })
          .style({ width: this.button, height: 44 }).onClick(() => { void this.run("安装", kind) }),
        Space(8),
        Button({ label: "刷新", disabled: this.busy }).design({ kind: "secondary" })
          .style({ width: this.button, height: 44 }).onClick(() => { void this.run("刷新", kind) }),
        Space(8),
        Button({ label: "卸载", disabled: this.busy }).design({ kind: "danger" })
          .style({ width: this.button, height: 44 }).onClick(() => { void this.run("卸载", kind) }),
      ]),
      Space(8),
      Button({ label: `原位替换 ${cardName(kind)}`, disabled: this.busy }).design({ kind: "secondary" })
        .style({ width: this.line, height: 44 }).onClick(() => { void this.run("替换", kind) }),
    ]).design({})
  }

  protected override buildContent(): UI {
    return Scroll({ axis: "vertical" }, [
      Column({}, [
        Text({ str: "586 前台双栏  /  0.3.5+10" }).design({ typography: "h2" }),
        TextField({ bind: this.pairing, placeholder: this.pairingStatus, obscureText: true,
          autoCorrect: false, capitalization: "none", maxLength: 1601 }).style({ width: this.line, height: 44 }),
        Space(8),
        Row({}, [
          Button({ label: "启动自动同步" }).design({ kind: "primary" }).style({ width: 144, height: 44 })
            .onClick(() => { void this.startLive() }),
          Space(8),
          Button({ label: "停止同步" }).design({ kind: "secondary" }).style({ width: this.button, height: 44 })
            .onClick(() => this.stopLive()),
        ]),
        Text({ str: this.liveStatus }).style({ width: this.line, height: 48, fontSize: 15, textColor: 0x90efce }),
        Text({ str: "自动数据仅显示在前台双栏，停止后恢复手动快照或模拟。" })
          .style({ width: this.line, height: 48, fontSize: 14, textColor: 0xd6e4e0 }),
        Text({ str: "桌面卡片" }).design({ typography: "h2" }),
        Text({ str: this.hardware }).style({ width: this.line, height: 58, fontSize: 15, textColor: 0x90efce }),
        Row({}, [
          Button({ label: "只读复查", disabled: this.busy }).style({ height: 44, width: this.button })
            .onClick(() => { void this.run("查询") }),
          Space(8),
          Button({ label: "打开前台双栏", disabled: this.busy }).design({ kind: "secondary" })
            .style({ height: 44, width: 144 }).onClick(() => { void this.run("镜片") }),
        ]),
        Text({ str: this.message }).style({ width: this.line, height: 60, fontSize: 15, textColor: 0xf4d99a }),
        this.controls("AA"),
        Space(12),
        this.controls("SCADA"),
        Space(16),
        Text({ str: "586 手动快照与模拟" }).design({ typography: "h2" }),
        Text({ str: this.source }).style({ width: this.line, height: 60, fontSize: 14, textColor: 0xd6e4e0 }),
        TextField({ bind: this.input, placeholder: "粘贴 C586/1 快照", maxLength: 128, autoCorrect: false })
          .style({ width: this.line, height: 44 }),
        Space(8),
        Button({ label: "保存快照并刷新已安装卡片", disabled: this.busy }).style({ width: this.line, height: 44 })
          .onClick(() => { void this.run("导入") }),
        Space(8),
        Button({ label: "清除快照并恢复模拟", disabled: this.busy }).design({ kind: "secondary" })
          .style({ width: this.line, height: 44 }).onClick(() => { void this.run("清除") }),
        Space(12),
        Text({ str: "每 60 秒请求定时刷新。快照仅供核对采集时刻，下一次更新才会隐藏过期值。" })
          .style({ width: this.line, height: 72, fontSize: 14, textColor: 0xb9c6ce }),
      ]).style({ width: full, padding: 16 }),
    ]).style({ width: full, height: full, backgroundColor: 0x071614 })
  }
}

export function main(_argv: string[]) {
  return appContext.runScene(ProbeScene, { on: "phone" })
}
