import Foundation

// A trial records delivery times, not authenticated sensor observations.
struct ScanTrial {
    static let limit: TimeInterval = 120
    struct Window {
        private(set) var callbacks = 0
        private(set) var advances = 0
        private(set) var duration: TimeInterval = 0
        private(set) var maxSilence: TimeInterval = 0
        private var silence: TimeInterval = 0

        mutating func advance(by elapsed: TimeInterval) {
            duration += elapsed
            silence += elapsed
            maxSilence = max(maxSilence, silence)
        }

        mutating func enter() { silence = 0 }

        mutating func record(increasing: Bool) {
            callbacks += 1
            if increasing {
                advances += 1
                silence = 0
            }
        }
    }

    private(set) var foreground = Window()
    private(set) var background = Window()
    private(set) var otherSources = 0
    private(set) var finished = false
    private var isBackground = false
    private var time: TimeInterval = 0
    private var source: UUID?
    private var highest: UInt32?

    init(expectedSource: UUID? = nil) { source = expectedSource }

    mutating func transition(background next: Bool, at elapsed: TimeInterval) {
        guard !finished, elapsed.isFinite, elapsed >= time else { return }
        let now = min(Self.limit, elapsed)
        if isBackground { background.advance(by: now - time) }
        else { foreground.advance(by: now - time) }
        time = now
        if time >= Self.limit { finish(at: time); return }
        if isBackground != next {
            isBackground = next
            if next { background.enter() } else { foreground.enter() }
        }
    }

    mutating func finish(at elapsed: TimeInterval) {
        guard !finished else { return }
        finished = true
        let delta = min(Self.limit, max(time, elapsed)) - time
        if isBackground { background.advance(by: delta) }
        else { foreground.advance(by: delta) }
        source = nil
        highest = nil
    }

    @discardableResult
    mutating func receive(_ data: Data, from id: UUID, background: Bool, at elapsed: TimeInterval) -> Bool {
        guard !finished, elapsed.isFinite, elapsed >= time else { return false }
        transition(background: background, at: elapsed)
        guard !finished, data.count == 24, data.starts(with: [0xff, 0xff, 1]) else { return false }
        if let source, source != id { otherSources += 1; return false }
        source = id
        let counter = data.dropFirst(3).prefix(4).reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
        let increasing = highest.map { counter > $0 } ?? true
        if background { self.background.record(increasing: increasing) }
        else { foreground.record(increasing: increasing) }
        if increasing { highest = counter }
        return increasing
    }
}

// An opt-in, time-bounded comparison of callback delivery, not sensor authentication.
struct RadioBaseline {
    enum Phase: String, Codable { case before, background, returned }
    enum End: String, Codable { case elapsed, interrupted, stopped, unavailable }
    struct Counts: Codable {
        var milliseconds = 0
        var callbacks = 0
        var advances = 0
        var longestGapMS = 0
        var lastAdvanceMS: Int?
        mutating func advance(to duration: Int) {
            milliseconds = duration
            longestGapMS = max(longestGapMS, duration - (lastAdvanceMS ?? 0))
        }
    }
    struct Report: Codable {
        var format = "R3-ordinary-1"
        var before = Counts()
        var background = Counts()
        var returned = Counts()
        var end: End?
    }

    private var trial: ScanTrial
    init(expectedSource: UUID? = nil) { trial = ScanTrial(expectedSource: expectedSource) }
    var otherSources: Int { trial.otherSources }
    private(set) var report = Report()
    private(set) var phase = Phase.before
    private var began = 0
    private var elapsed: TimeInterval = 0
    private var key: WritableKeyPath<Report, Counts> {
        switch phase {
        case .before: return \Report.before
        case .background: return \Report.background
        case .returned: return \Report.returned
        }
    }

    @discardableResult mutating func tick(_ time: TimeInterval) -> Bool {
        guard report.end == nil, time.isFinite, time >= elapsed else { return false }
        elapsed = min(time, ScanTrial.limit)
        report[keyPath: key].advance(to: Int(elapsed * 1000) - began)
        if elapsed >= ScanTrial.limit {
            trial.finish(at: elapsed)
            report.end = .elapsed
            return false
        }
        return true
    }

    mutating func transition(background: Bool, at time: TimeInterval) {
        guard tick(time), background != (phase == .background) else { return }
        guard phase != .returned else { finish(.interrupted, at: time); return }
        phase = background ? .background : .returned
        began = Int(elapsed * 1000)
        trial.transition(background: background, at: elapsed)
    }

    @discardableResult mutating func receive(_ data: Data, from source: UUID, at time: TimeInterval) -> Bool {
        guard tick(time) else { return false }
        let previous = trial.foreground.callbacks + trial.background.callbacks
        let fresh = trial.receive(data, from: source, background: phase == .background, at: elapsed)
        guard trial.foreground.callbacks + trial.background.callbacks > previous else { return false }
        let field = key
        report[keyPath: field].callbacks += 1
        if fresh {
            report[keyPath: field].advances += 1
            report[keyPath: field].lastAdvanceMS = report[keyPath: field].milliseconds
        }
        return fresh
    }

    mutating func finish(_ reason: End, at time: TimeInterval) {
        guard tick(time) else { return }
        trial.finish(at: time)
        report.end = reason
    }
}

// .stale is still a running activity with outdated content. It is not a fresh radio sample.
struct ComparisonTrial {
    enum Mode: String, Codable { case ordinary, live }
    struct Receipt: Encodable {
        let format = "R3-comparison-2"
        let pair: UUID
        let mode: Mode
        let continuity: Bool
        let radio: RadioBaseline.Report
    }

    let mode: Mode
    private(set) var measurement: RadioBaseline
    private(set) var continuity = true
    var receipt: Receipt? {
        guard measurement.report.end != nil else { return nil }
        return Receipt(pair: pair, mode: mode, continuity: continuity, radio: measurement.report)
    }

    // Only the independent lab keeps this reference, in memory, between the two arms.
    struct Reference {
        fileprivate let source: UUID
        fileprivate let pair: UUID
    }
    private let pair: UUID
    private var source: UUID?
    var reference: Reference? {
        guard mode == .ordinary, continuity, measurement.report.end == .elapsed,
              measurement.report.before.advances > 0, measurement.report.returned.advances > 0,
              let source else { return nil }
        return Reference(source: source, pair: pair)
    }

    init(live: Bool, reference: Reference? = nil) {
        mode = live ? .live : .ordinary
        let baseline = live ? reference : nil
        pair = baseline?.pair ?? UUID()
        source = baseline?.source
        measurement = RadioBaseline(expectedSource: source)
    }

    // Check before advancing the deadline: a delayed termination after suspension is inconclusive.
    @discardableResult mutating func observe(at time: TimeInterval, valid: Bool) -> Bool {
        guard measurement.report.end == nil else { return false }
        guard valid else {
            continuity = false
            measurement.finish(.interrupted, at: time)
            return false
        }
        return measurement.tick(time)
    }

    mutating func transition(background: Bool, at time: TimeInterval, valid: Bool) {
        guard observe(at: time, valid: valid) else { return }
        measurement.transition(background: background, at: time)
    }

    mutating func receive(_ bytes: Data, from id: UUID, at time: TimeInterval, valid: Bool) -> Bool {
        guard observe(at: time, valid: valid) else { return false }
        let fresh = measurement.receive(bytes, from: id, at: time)
        if fresh && source == nil { source = id }
        return fresh
    }

    mutating func stop(at time: TimeInterval) { measurement.finish(.stopped, at: time) }
}
