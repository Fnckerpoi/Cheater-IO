import Foundation
@main struct SampleHost {
    @MainActor static func main() async throws {
        let recovery = CommandLine.arguments.contains("--recovery")
        let expected = recovery ? 4 : 3
        var count = 0
        let service = DualCardSync {
            count += 1
            let now = Date()
            var monitor = SensorMonitor()
            for t in 1...3 {
                let reading = SensorReading(counter: 123, centiCelsius: 2345, pascals: 101325)
                monitor.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: Double(t))), now: Double(t))
            }
            if !recovery && count == 3 { return nil }
            // Simulate independent expiry without delaying the test for 90 seconds.
            let refreshed = recovery && count >= 4 ? now.addingTimeInterval(-91) : now
            let uptime: TimeInterval = recovery && count >= 3 ? 14 : 3
            return DualCardSnapshot(status: count == 1 ? .running : .completed, lastRefresh: refreshed,
                                    refreshFailed: false, activeMonitor: monitor, now: now, uptime: uptime)
        }
        service.enable()
        defer { service.disable() }
        for _ in 0..<200 {
            if service.boundPort != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard service.boundPort == 8443, let key = service.pairing else { fatalError("Listener not ready") }
        FileHandle.standardOutput.write(Data((key + "\n").utf8))
        if recovery {
            for _ in 0..<500 where service.lastSent == nil { try await Task.sleep(for: .milliseconds(20)) }
            precondition(count == 1 && service.lastSent != nil)
            service.suspend()
            precondition(service.boundPort == nil && service.lastSent == nil)
            // Miss the next 2 s poll and return before the first retry.
            try await Task.sleep(for: .milliseconds(2600))
            service.resume()
            precondition(service.pairing == key)
        }
        for _ in 0..<1000 {
            if count == expected { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(150))
        precondition(count == expected && service.lastSent != nil)
    }
}
