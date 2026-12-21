import { Column, Text, UIWidget, storage, type UI, type WidgetUpdateContext } from "rapp"

export type Kind = "AA" | "SCADA"
type Trigger = WidgetUpdateContext["reason"]
type Reading = { title: string, value: string, detail: string }
type Tick = { reason: Trigger, at: number }
type Sample = { count: number, trigger: string, generation: number, ticks: Tick[], reading?: Reading }
export const snapshotKey = "cards.input.v1"
export const triggers = { initial: "首次", manual: "手动", interval: "定时", reconnect: "重连" }
const statuses: Record<string, string> = {
  selected: "已选会话", submitted: "已提交", running: "执行中", approval: "等待审批",
  completed: "已完成", failed: "执行失败", idle: "空闲", unknown: "状态未知",
}

export function timeLabel(ms: number): string {
  const d = new Date(ms)
  return [d.getHours(), d.getMinutes(), d.getSeconds()].map(n => String(n).padStart(2, "0")).join(":")
}

// Only accept the six fields produced by the 586 export. Never evaluate free-form text.
export function parseSnapshot(raw: string, now: number) {
  if (typeof raw !== "string" || raw.length > 96 || /[^0-9a-zC/|-]/.test(raw)) return
  const fields = raw.split("|")
  if (fields.length !== 6 || fields[0] !== "C586/1") return
  const [, a, status, s, t, p] = fields
  const [aa, sensor, temp, pressure] = [a, s, t, p].map(Number)
  if (![aa, sensor, temp, pressure].every(Number.isSafeInteger) ||
      [aa, sensor, temp, pressure].map(String).join("|") !== [a, s, t, p].join("|")) return
  if (aa === 0 ? status !== "none" : a.length !== 13 || aa < 0 || aa > now || !Object.keys(statuses).includes(status)) return
  if (sensor === 0 ? temp !== 0 || pressure !== 0 : s.length !== 13 || sensor < 0 || sensor > now ||
      temp < -4000 || temp > 12500 || pressure < 30000 || pressure > 120000) return
  const freshAA = aa > 0 && now - aa < 90000
  const freshSCADA = sensor > 0 && now - sensor < 10000
  return { freshAA, freshSCADA,
    nextExpiry: Math.min(freshAA ? aa + 90000 : Infinity, freshSCADA ? sensor + 10000 : Infinity),
    AA: { title: "FPS-Agent 快照", value: freshAA ? statuses[status] : aa ? "已过期" : "无数据",
      detail: aa ? timeLabel(aa) : "待查询" },
    SCADA: { title: "SCADA 快照", value: freshSCADA ? `${(temp / 100).toFixed(2)} °C` : sensor ? "已过期" : "无数据",
      detail: freshSCADA ? `${(Math.round(pressure / 10) / 100).toFixed(2)} kPa` : "待采样" },
    sensorTime: sensor ? timeLabel(sensor) : "",
  }
}

export function initialModel(generation: number, kind?: Kind, raw?: string | null): Sample {
  const model: Sample = { count: 0, trigger: "预览", generation, ticks: [] }
  if (kind && raw != null) model.reading = snapshotReading(kind, raw, generation)
  return model
}

function snapshotReading(kind: Kind, raw: string, at: number): Reading {
  const data = parseSnapshot(raw, at)
  const view = data?.[kind] ?? { title: `${kind === "AA" ? "FPS-Agent" : kind} 快照`, value: raw === "expired" ? "已过期" : "不可用", detail: "待导入" }
  if (data && kind === "SCADA" && data.sensorTime) view.title = `快照 ${data.sensorTime}`
  return view
}

async function advance(kind: Kind, old: Readonly<Sample>, ctx: WidgetUpdateContext): Promise<Sample> {
  if (ctx.signal.aborted) throw new Error("刷新已取消")
  const ticks = [...(old.ticks ?? []).slice(-7), { at: ctx.now, reason: ctx.reason }]
  const next: Sample = { count: old.count + 1, trigger: triggers[ctx.reason], generation: old.generation ?? 0, ticks }
  let raw: string | undefined
  try { raw = await storage.get<string>(snapshotKey) ?? undefined } catch { raw = "" }
  if (ctx.signal.aborted) throw new Error("刷新已取消")
  if (raw !== undefined) next.reading = snapshotReading(kind, raw, Math.max(ctx.now, Date.now()))
  // A callback is not a device acknowledgement. Store only timing, never readings.
  try {
    await storage.set(`cards.ticks.${kind}`, { generation: next.generation, ticks, count: next.count })
  } catch { /* A limited Host can still render the on-lens counter. */ }
  if (ctx.signal.aborted) throw new Error("刷新已取消")
  return next
}

export function timing(receipt: Sample | null | undefined, generation: number): string {
  if (!generation || receipt?.generation !== generation || !Array.isArray(receipt.ticks)) return "暂无本次安装的回调记录"
  const ticks = receipt.ticks.slice(-8).filter(t => t && Number.isSafeInteger(t.at) && t.at > 0 &&
    Object.keys(triggers).includes(t.reason))
  if (!ticks.length || !Number.isSafeInteger(receipt.count)) return "暂无有效回调"
  const intervals = ticks.filter(t => t.reason === "interval")
  const delta = intervals.length < 2 ? 0 : intervals[intervals.length - 1].at - intervals[intervals.length - 2].at
  const last = ticks[ticks.length - 1]
  const history = ticks.map(t => triggers[t.reason][0]).join(" → ")
  return `回调 #${receipt.count} ${triggers[last.reason]} ${timeLabel(last.at)}\n${history}\n`
    + (delta > 0 ? `定时间隔 ${(delta / 1000).toFixed(1)} 秒` : "待两次定时回调")
}

function render(width: number, height: number, simulated: Reading, model: Readonly<Sample>): UI {
  const font = Math.max(1, Math.floor(Math.min(width / 9, height / 5.5)))
  const data = model.reading ?? simulated
  return Column({ align: "center", justify: "center" }, [
    Text({ str: data.title }).style({ fontSize: font, textColor: 0x90efce }),
    Text({ str: data.value }).style({ fontSize: Math.floor(font * 1.25), textColor: 0xffffff }),
    Text({ str: data.detail }).style({ fontSize: font, textColor: 0xd6e4e0 }),
    Text({ str: `${model.trigger} #${model.count}` }).style({ fontSize: font, textColor: 0xb9c6ce }),
  ]).style({ width, height, backgroundColor: 0x000000 })
}

export class AAWidget extends UIWidget<Sample> {
  get previewModel() { return initialModel(0) }
  build(model: Readonly<Sample>): UI {
    return render(this.viewport.width, this.viewport.height,
      { title: "FPS-Agent 模拟", value: `进度 ${(model.count % 11) * 10}%`, detail: "测试数据" }, model)
  }
  update(old: Readonly<Sample>, ctx: WidgetUpdateContext) { return advance("AA", old, ctx) }
}

export class ScadaWidget extends UIWidget<Sample> {
  get previewModel() { return initialModel(0) }
  build(model: Readonly<Sample>): UI {
    return render(this.viewport.width, this.viewport.height,
      { title: "SCADA 模拟", value: `${(22 + model.count % 20 / 10).toFixed(1)} °C`, detail: "测试数据" }, model)
  }
  update(old: Readonly<Sample>, ctx: WidgetUpdateContext) { return advance("SCADA", old, ctx) }
}
