import Foundation

// The lock screen receives only the time of the last matching radio event.
struct ScanState: Codable, Hashable {
    var observedAt: Date?
    static let lifetime: TimeInterval = 10

    func valid(at now: Date) -> Bool {
        guard let observedAt else { return false }
        return (0..<Self.lifetime).contains(now.timeIntervalSince(observedAt))
    }
}

#if os(iOS)
import ActivityKit

struct ScanAttributes: ActivityAttributes {
    typealias ContentState = ScanState
}
#endif
