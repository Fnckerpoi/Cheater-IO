import Foundation

@main struct CheckState {
    static func main() throws {
        let time = Date(timeIntervalSince1970: 1800000000)
        precondition(!ScanState().valid(at: time))
        let snapshot = ScanState(observedAt: time)
        precondition(!snapshot.valid(at: time.addingTimeInterval(-1)))
        precondition(snapshot.valid(at: time))
        precondition(snapshot.valid(at: time.addingTimeInterval(9.999)))
        precondition(!snapshot.valid(at: time.addingTimeInterval(10)))
        let data = try JSONEncoder().encode(snapshot)
        let keys = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        precondition(keys?.count == 1 && keys?["observedAt"] != nil)
        if CommandLine.arguments.count == 1 { print("Scan state: 5 age cases and single-field privacy check passed") }
        let source = UUID(), other = UUID()
        func packet(_ n: UInt32) -> Data {
            var counter = n.bigEndian
            return Data([255, 255, 1]) + withUnsafeBytes(of: &counter) { Data($0) } + Data(repeating: 0, count: 17)
        }
        func paired(live: Bool, invalidAt: Double? = nil, control: ComparisonTrial.Reference? = nil) -> ComparisonTrial {
            var t = ComparisonTrial(live: live, reference: control)
            precondition(t.receipt == nil)
            for n in 1...19 {
                precondition(t.receive(packet(UInt32(n)), from: source, at: Double(n), valid: true))
            }
            t.transition(background: true, at: 20, valid: true)
            if let invalidAt {
                precondition(!t.observe(at: invalidAt, valid: false))
                precondition(!t.receive(packet(88), from: source, at: invalidAt + 1, valid: true))
                return t
            }
            if live {
                for n in 21...99 {
                    precondition(t.receive(packet(UInt32(n)), from: source, at: Double(n), valid: true))
                }
            }
            t.transition(background: false, at: 100, valid: true)
            precondition(t.receive(packet(101), from: source, at: 101, valid: true))
            precondition(!t.observe(at: 120, valid: true))
            return t
        }
        let reference = paired(live: false)
        guard let control = reference.reference else { fatalError("Missing baseline") }
        let live = paired(live: true, control: control)
        precondition(live.receipt?.pair == reference.receipt?.pair)
        precondition(paired(live: false).receipt?.pair != reference.receipt?.pair)
        var alternative = ComparisonTrial(live: true, reference: control)
        precondition(!alternative.receive(packet(1), from: other, at: 0.1, valid: true))
        precondition(alternative.measurement.otherSources == 1 && alternative.measurement.report.before.callbacks == 0)
        precondition(alternative.receive(packet(2), from: source, at: 0.2, valid: true))
        precondition(!alternative.receive(packet(3), from: other, at: 0.3, valid: true))
        precondition(alternative.measurement.report.before.advances == 1)
        var aborted = ComparisonTrial(live: false)
        aborted.stop(at: 3)
        precondition(aborted.reference == nil && live.reference == nil)
        let output = String(decoding: try JSONEncoder().encode(live.receipt), as: UTF8.self)
        precondition(!output.contains(source.uuidString) && !output.contains(other.uuidString))
        let early = paired(live: true, invalidAt: 42), delayed = paired(live: true, invalidAt: 131)
        precondition(reference.receipt?.radio.background.longestGapMS == 80000)
        precondition(live.receipt?.radio.background.longestGapMS == 1000)
        precondition(live.receipt?.radio.background.advances == 79 && live.receipt?.radio.returned.advances == 1)
        precondition(live.receipt?.continuity == true && reference.receipt?.continuity == true)
        precondition(early.receipt?.radio.end == .interrupted && early.receipt?.continuity == false)
        precondition(delayed.receipt?.continuity == false && delayed.receipt?.radio.background.advances == 0)
        var repeated = ComparisonTrial(live: true)
        repeated.transition(background: true, at: 18, valid: true)
        repeated.transition(background: false, at: 90, valid: true)
        repeated.transition(background: true, at: 91, valid: true)
        precondition(repeated.receipt?.radio.end == .interrupted)
        if CommandLine.arguments.dropFirst() == ["--comparison-json"] {
            for value in [reference, live, early, delayed, repeated] {
                print(String(decoding: try JSONEncoder().encode(value.receipt), as: UTF8.self))
            }
            return
        }
        print("Comparison phases, early exit, delayed termination and interruption passed")
        var trial = ScanTrial()
        precondition(!trial.receive(packet(1).dropLast(), from: other, background: false, at: 0))
        precondition(!trial.receive(packet(1) + Data([0]), from: other, background: false, at: 1))
        var wrong = packet(2); wrong[2] = 2
        precondition(!trial.receive(wrong, from: other, background: false, at: 2))
        precondition(trial.receive(packet(255), from: source, background: false, at: 3))
        precondition(!trial.receive(packet(256), from: other, background: false, at: 4))
        precondition(trial.receive(packet(256), from: source, background: false, at: 5))
        precondition(!trial.receive(packet(256), from: source, background: false, at: 6))
        precondition(!trial.receive(packet(255), from: source, background: false, at: 9))
        precondition(!trial.receive(packet(257), from: source, background: false, at: 8))
        trial.transition(background: true, at: 20)
        precondition(trial.foreground.callbacks == 4 && trial.foreground.advances == 2 && trial.otherSources == 1)
        precondition(trial.foreground.maxSilence == 15)
        precondition(!trial.receive(packet(256), from: source, background: true, at: 35))
        precondition(trial.receive(packet(258), from: source, background: true, at: 50))
        precondition(!trial.receive(packet(257), from: source, background: true, at: 70))
        trial.transition(background: false, at: 100)
        precondition(trial.background.callbacks == 3 && trial.background.advances == 1)
        precondition(trial.background.duration == 80 && trial.background.maxSilence == 50)
        precondition(trial.receive(packet(259), from: source, background: false, at: 102))
        precondition(!trial.receive(packet(260), from: source, background: false, at: 120))
        trial.finish(at: 140)
        precondition(trial.finished && trial.foreground.duration == 40 && trial.foreground.maxSilence == 18)
        var silent = ScanTrial()
        silent.transition(background: true, at: 20)
        silent.transition(background: false, at: 100)
        silent.finish(at: 145)
        precondition(silent.background.maxSilence == 80 && silent.background.callbacks == 0)
        precondition(silent.foreground.duration == 40 && silent.foreground.maxSilence == 20)
        var ended = ScanTrial()
        ended.receive(packet(.max), from: source, background: false, at: 1)
        precondition(!ended.receive(packet(0), from: source, background: false, at: 2))
        ended.finish(at: 4)
        precondition(ended.foreground.advances == 1 && ended.foreground.maxSilence == 3)
        print("Scan intervals passed: framing, sources, counter order, phase gaps, no callbacks, cutoff and early stop")
    }
}
