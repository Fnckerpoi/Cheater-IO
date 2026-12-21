import ActivityKit
import SwiftUI
import WidgetKit

@main struct ScanWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScanAttributes.self) { context in
            HStack {
                Image(systemName: "antenna.radiowaves.left.and.right")
                Text("FPS-SCADA · 广播试验")
                Spacer()
                label(context)
            }.font(.callout).padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text("FPS-SCADA") }
                DynamicIslandExpandedRegion(.trailing) { label(context) }
            } compactLeading: {
                Image(systemName: "antenna.radiowaves.left.and.right")
            } compactTrailing: {
                Text(context.isStale ? "--" : "BLE")
            } minimal: {
                Image(systemName: context.isStale ? "clock" : "antenna.radiowaves.left.and.right")
            }
        }
    }

    @ViewBuilder private func label(_ context: ActivityViewContext<ScanAttributes>) -> some View {
        if let time = context.state.observedAt {
            if context.isStale { Text("广播已过期") }
            else { Text(time, style: .relative).monospacedDigit() }
        } else { Text("等待广播") }
    }
}
