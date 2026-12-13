import Foundation

struct Proximity {
    static let staleAfter: TimeInterval = 10
    static let removeAfter: TimeInterval = 30
    var settings = SensorSettings()
    init(settings: SensorSettings = SensorSettings()) { self.settings = settings }
    private(set) var consecutive = 0
    private(set) var near = false
    private(set) var stale = false
    private(set) var lastPacket: TimeInterval?
    private(set) var lastNear: TimeInterval?
    private var observed: TimeInterval = 0

    mutating func tick(_ now: TimeInterval) {
        observed = max(observed, now)
        if let lastPacket, observed - lastPacket >= Self.staleAfter { consecutive = 0 }
        guard let lastNear else { return }
        let age = observed - lastNear
        if !stale && age >= Self.staleAfter {
            stale = true
            near = false
            consecutive = 0
        }
        if age >= Self.removeAfter {
            self.lastNear = nil
            stale = false
            consecutive = 0
        }
    }

    mutating func accept(rssi: Int, at captured: TimeInterval, now: TimeInterval? = nil) -> Bool {
        let time = now ?? captured
        tick(time)
        guard captured >= (lastPacket ?? 0), captured <= time, observed - captured < Self.staleAfter,
              (-127...20).contains(rssi) else { return false }
        lastPacket = captured
        if near {
            near = rssi >= settings.exitThreshold
        } else {
            consecutive = rssi >= settings.threshold ? consecutive + 1 : 0
            near = consecutive >= 3
        }
        if near {
            consecutive = 0
            stale = false
            lastNear = captured
        }
        return near
    }
}

struct SensorMonitor {
    var gate = Proximity()
    private(set) var valid = 0, replayed = 0, rejected = 0
    private(set) var latest: SensorSample?
    private(set) var reading: SensorReading?
    private(set) var age: Int?

    mutating func tick(_ now: TimeInterval) {
        gate.tick(now)
        if gate.lastNear == nil { reading = nil }
        age = gate.lastNear.map { max(0, Int(now - $0)) }
    }

    // A valid packet might have expired during Keychain I/O or a main queue stall.
    mutating func receive(_ result: SensorResult, now: TimeInterval) {
        tick(now)
        switch result {
        case .replay: replayed += 1
        case .rejected, .storageFailure: rejected += 1
        case .valid(let sample):
            guard sample.captured >= (gate.lastPacket ?? 0), sample.captured <= now,
                  now - sample.captured < Proximity.staleAfter else { rejected += 1; return }
            latest = sample
            valid += 1
            if gate.accept(rssi: sample.rssi, at: sample.captured, now: now) {
                reading = sample.reading
                age = Int(now - sample.captured)
            }
        }
    }

    mutating func resetReadings() {
        gate = Proximity()
        latest = nil
        reading = nil
        age = nil
    }
}

struct SensorCaption {
    enum State: String {
        case idle = "等待近距读数"
        case submitted = "已交给宿主，镜片显示待核实"
        case requested = "已请求清屏，等待确认"
        case uncertain = "镜片清屏结果未知"
        case confirmed = "已确认镜片清空"
    }

    private(set) var state = State.idle
    private(set) var pendingID: UUID?
    private var closedAt: TimeInterval?
    private var confirmedAt: TimeInterval?

    mutating func offer(captured: TimeInterval, now: TimeInterval) -> Bool {
        guard pendingID == nil, captured <= now, (now - captured < Proximity.staleAfter),
              captured > (confirmedAt ?? -1) else { return false }
        state = .submitted
        return true
    }

    mutating func close(now: TimeInterval) -> Bool {
        guard state == .submitted else { return false }
        pendingID = UUID()
        closedAt = now
        state = .requested
        return true
    }

    mutating func tick(_ now: TimeInterval) {
        if state == .requested, let closedAt, now - closedAt >= 8 { state = .uncertain }
    }

    mutating func confirm(_ id: UUID, now: TimeInterval) -> Bool {
        guard id == pendingID else { return false }
        state = .confirmed
        confirmedAt = now
        pendingID = nil
        return true
    }
}
