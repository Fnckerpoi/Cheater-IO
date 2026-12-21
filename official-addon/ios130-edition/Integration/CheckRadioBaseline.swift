import Foundation

@main struct CheckRadioBaseline {
    static func main() throws {
        let source = UUID(), other = UUID()
        func packet(_ n: UInt32) -> Data {
            var counter = n.bigEndian
            return Data([255, 255, 1]) + withUnsafeBytes(of: &counter) { Data($0) } + Data(repeating: 0, count: 17)
        }
        var m = RadioBaseline()
        m.receive(packet(254).dropLast(), from: other, at: 1)
        m.receive(packet(255), from: source, at: 2)
        m.receive(packet(256), from: source, at: 4)
        m.receive(packet(257), from: other, at: 6)
        m.receive(packet(255), from: source, at: 9)
        m.transition(background: true, at: 20)
        m.receive(packet(256), from: source, at: 21)
        m.receive(packet(257), from: source, at: 32)
        m.transition(background: true, at: 35)
        m.receive(packet(261), from: source, at: 34)
        m.transition(background: false, at: 100)
        m.receive(packet(258), from: source, at: 101)
        m.receive(packet(259), from: source, at: 120)
        let report = m.report
        precondition(report.end == .elapsed && report.before.milliseconds == 20000)
        precondition(report.before.callbacks == 3 && report.before.advances == 2 && report.before.longestGapMS == 16000)
        precondition(report.background.milliseconds == 80000 && report.background.longestGapMS == 68000)
        precondition(report.background.callbacks == 2 && report.background.advances == 1)
        precondition(report.returned.milliseconds == 20000 && report.returned.longestGapMS == 19000)
        precondition(report.returned.callbacks == 1 && report.returned.advances == 1)
        let data = try JSONEncoder().encode(report)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { fatalError() }
        precondition(Set(json.keys) == ["format", "before", "background", "returned", "end"])
        for phase in ["before", "background", "returned"] {
            guard let stats = json[phase] as? [String: Int] else { fatalError() }
            precondition(Set(stats.keys) == ["milliseconds", "callbacks", "advances", "longestGapMS", "lastAdvanceMS"])
        }
        var silent = RadioBaseline()
        silent.transition(background: true, at: 20)
        silent.transition(background: false, at: 110)
        silent.finish(.stopped, at: 111)
        precondition(silent.report.background.longestGapMS == 90000 && silent.report.background.advances == 0)
        precondition(silent.report.end == .stopped && silent.report.returned.milliseconds == 1000)
        var suspended = RadioBaseline()
        suspended.transition(background: true, at: 20)
        suspended.transition(background: false, at: 135)
        precondition(suspended.report.end == .elapsed && suspended.report.background.longestGapMS == 100000)
        precondition(suspended.report.returned.milliseconds == 0)
        var interrupted = RadioBaseline()
        interrupted.transition(background: true, at: 3)
        interrupted.transition(background: false, at: 5)
        interrupted.transition(background: true, at: 7)
        precondition(interrupted.report.end == .interrupted && interrupted.report.returned.milliseconds == 2000)
        if CommandLine.arguments.dropFirst() == ["--json-samples"] {
            var backgroundOnlyGap = RadioBaseline()
            backgroundOnlyGap.receive(packet(1), from: source, at: 1)
            backgroundOnlyGap.receive(packet(2), from: source, at: 10)
            backgroundOnlyGap.receive(packet(3), from: source, at: 19)
            backgroundOnlyGap.transition(background: true, at: 20)
            backgroundOnlyGap.transition(background: false, at: 100)
            backgroundOnlyGap.receive(packet(4), from: source, at: 102)
            backgroundOnlyGap.tick(120)
            for value in [report, silent.report, suspended.report, interrupted.report, backgroundOnlyGap.report] {
                print(String(decoding: try JSONEncoder().encode(value), as: UTF8.self))
            }
            return
        }
        print("Three phases: timing, gaps, replay, identity filtering, interruption, cutoff and minimal report passed")
    }
}
