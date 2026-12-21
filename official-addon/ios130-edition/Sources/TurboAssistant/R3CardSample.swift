import Foundation

/// Ephemeral view of one observation. Contains no account identifiers or login credentials.
struct R3CardSample {
    let snapshot: DualCardSnapshot?
    let status: AAStatus?
    let input: String
    let summary: String
    let reading: SensorReading?

    init(_ timeline: AATimeline, account: AAAccount, refreshFailed: Bool, monitor: SensorMonitor?,
         now: Date, uptime: TimeInterval, refreshedSince: Date? = nil) {
        let current = account.current?.selection.session ?? ""
        let valid = !refreshFailed && !account.locked && !account.token.isEmpty && !current.isEmpty
            && (timeline.homeTurn == nil || timeline.homeTurn?.session == current)
        let turn = valid && account.showCard ? timeline.homeTurn : nil
        let value = turn?.status ?? timeline.status
        let accepted = DualCardSnapshot(status: value, lastRefresh: timeline.stateReceivedAt,
                                        refreshFailed: !valid, activeMonitor: monitor, now: now, uptime: uptime,
                                        refreshedSince: refreshedSince)
        snapshot = accepted
        status = accepted?.hasWorkbench == true ? value : nil
        reading = accepted?.hasSensor == true ? monitor?.reading : nil
        input = status == nil ? "" : Self.line(turn?.input ?? "", prefix: "问 ", token: account.token)
        summary = status == .completed && account.showSummary && !input.isEmpty
            ? Self.line(turn?.summary ?? "", prefix: "答 ", token: account.token) : ""
    }

    // Each 232 px line has room for 14 full-width characters at 16 px, including the role.
    private static func line(_ source: String, prefix: String, token: String) -> String {
        let clean = source.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !clean.isEmpty, token.isEmpty || !source.contains(token),
              !["bearer ", "sk-", "password", "token=", "密钥", "密码", "验证码"].contains(where: clean.lowercased().contains)
        else { return "" }
        let normalized = clean.replacingOccurrences(of: "|", with: "｜")
        var excerpt = ""
        for ch in normalized {
            if excerpt.count == 12 || excerpt.utf8.count + ch.utf8.count > 41 {
                if excerpt.isEmpty { return "" }
                if excerpt.count == 12 { excerpt.removeLast() }
                return prefix + excerpt + "…"
            }
            excerpt.append(ch)
        }
        return prefix + excerpt
    }
}

#if os(iOS)
import SwiftUI
import UIKit

@MainActor struct R3SourcePreview: View {
    @ObservedObject var workbench: AAWorkbenchModel
    @ObservedObject var sensor: SensorScanner
    let eligible: () -> Bool
    let refreshedSince: () -> Date?
    @State private var visible = false
    #if R3_RADIO_CHECK
    @State private var recorded = ""
    #endif

    var body: some View {
        Section("R3 原生数据 · 仅本机预览") {
            Toggle("预览当前数据", isOn: $visible)
            if visible {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    if eligible() {
                        let sample = R3CardSample(workbench.result, account: workbench.account,
                            refreshFailed: workbench.refreshFailed || workbench.storageLocked,
                            monitor: sensor.active ? sensor.monitor : nil, now: Date(), uptime: sensorNow(),
                            refreshedSince: refreshedSince())
                        VStack(alignment: .leading, spacing: 8) {
                            Text("FPS-Agent工作台").font(.headline)
                            if !sample.input.isEmpty { Text(verbatim: sample.input) }
                            if !sample.summary.isEmpty { Text(verbatim: sample.summary) }
                            Text(sample.status?.rawValue ?? "等待工作台刷新")
                            Divider()
                            Text("FPS-SCADA").font(.headline)
                            if let reading = sample.reading {
                                Text(verbatim: reading.temperature + "   " + reading.pressure).monospacedDigit()
                            } else {
                                Text(sensor.active ? "等待有效近距读数" : "传感器扫描未开启")
                            }
                        }.privacySensitive()
                    }
                }
            }
            #if R3_RADIO_CHECK
            if visible {
                Button("仅记录两路是否可用（不含正文和数值）") {
                    guard eligible() else { return }
                    let sample = R3CardSample(workbench.result, account: workbench.account,
                        refreshFailed: workbench.refreshFailed || workbench.storageLocked,
                        monitor: sensor.active ? sensor.monitor : nil, now: Date(), uptime: sensorNow(),
                        refreshedSince: refreshedSince())
                    let flags = LabReceipt.preview(sample)
                    recorded = LabReceipt.save(flags, as: "r3-source-presence.json")
                }
                if !recorded.isEmpty { Text(recorded).font(.footnote) }
            }
            #endif
            Text("仅显示当前有效数据，与写入联调的模拟值分开。问答遵循工作台镜片选项，未向眼镜发送。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in visible = false }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in visible = false }
        .onDisappear { visible = false }
    }
}
#endif
