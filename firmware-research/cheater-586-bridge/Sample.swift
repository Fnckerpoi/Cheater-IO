import Foundation

@main struct BridgeSample {
    @MainActor static func main() async throws {
        if CommandLine.arguments.dropFirst() == ["--wire-query"] {
            FileHandle.standardOutput.write(try DashboardWire.query(sequence: 7392))
            return
        }
        if CommandLine.arguments.dropFirst() == ["--wire-reply"] {
            let bytes = FileHandle.standardInput.readDataToEndOfFile()
            let reply = try DashboardWire.reply(bytes)
            let link = UUID()
            var session = DashboardSession()
            guard let read = session.beginRead(connection: link, sequence: 7392, at: 1, date: Date(), uptime: 1),
                  session.receiveConfig(reply.body, request: read, connection: link, sequence: reply.sequence,
                                        verified: [.scada], at: 10) != nil, session.state == .ready
            else { throw DashboardBridge.Invalid.frame }
            print("Swift query -> Objective-C reference -> Swift configuration passed.")
            return
        }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--tls-host" {
            try await RelayTLSHost().run(mode: CommandLine.arguments[2])
            return
        }
        let now: Int64 = 1_800_000_000_000
        func update(_ text: String) throws -> [String: Any] {
            try DashboardBridge.update(text, nowMS: now)
        }
        func expect(_ text: String, _ data: String) throws {
            let msg = try update(text)
            precondition((msg["payload"] as? [String: String])?["data"] == data)
        }
        var monitor = SensorMonitor()
        for tick in 1...3 {
            let reading = SensorReading(counter: UInt32(tick), centiCelsius: 2571, pascals: 101920)
            monitor.receive(.valid(SensorSample(reading: reading, rssi: -55, captured: Double(tick))), now: Double(tick))
        }
        let date = Date(timeIntervalSince1970: Double(now) / 1000)
        let sample = DualCardSnapshot(status: .running, lastRefresh: date.addingTimeInterval(-1),
            refreshFailed: false, activeMonitor: monitor, now: date, uptime: 12.5)?.text ?? DualCardExchange.empty
        precondition(sample == "C586/1|1799999999000|running|1799999990500|2571|101920")
        try expect(sample, "3|89000|2571|101920|500")
        try expect("C586/1|0|none|0|0|0", "0|0|0|0|0")
        try expect("C586/1|1799999910000|running|1799999999999|-4000|30000", "0|0|-4000|30000|9999")
        try expect("C586/1|1799999999999|idle|1799999990000|12500|120000", "7|89999|0|0|0")
        for bad in [sample + "|private", sample.replacingOccurrences(of: "running", with: "arbitrary"),
                    sample.replacingOccurrences(of: "2571", with: "02571"),
                    "C586/1|1800000000001|running|0|0|0", "C586/1|0|running|0|0|0",
                    "C586/1|0|none|1799999999999|12501|120000", "C586/1|0|none|0|123|45000"] {
            precondition((try? update(bad)) == nil)
        }
        let delayed = try DashboardBridge.update(sample, nowMS: now, reserveMS: 500)
        precondition((delayed["payload"] as? [String: String])?["data"] == "3|88500|0|0|0")
        precondition((try? DashboardBridge.frame([:], sequence: 0)) == nil)
        let binding = AABinding(selection: AASelection(runtime: "pc", session: "demo"), computer: "test")
        var account = AAAccount(user: "user", token: "secret-demo", bindings: [binding], active: "pc",
                                showCard: true, showSummary: true)
        func message(_ role: String, _ text: String, _ id: String) -> Object {
            ["type": "message", "role": role, "content": ["text": text], "status": "done", "turnId": id]
        }
        let first = [message("user", "检查构建", "a"), message("assistant", "构建通过", "a")]
        let second = first + [message("user", "核对温度", "b")]
        let end = second + [message("assistant", "温度正常", "b")]
        func preview(_ rows: [Object], _ status: String, failed: Bool = false, reserve: Int64 = 0) throws -> Object {
            let state: Object = ["sessionId": "demo", "runtimeId": "pc", "status": status]
            var value = try AATimeline.evaluate(binding, state: ["state": state], timeline: ["sessionId": "demo", "items": rows])
            value.stateReceivedAt = date.addingTimeInterval(-1)
            return try DashboardBridge.update(value, account: account, refreshFailed: failed, monitor: monitor,
                                              now: date, uptime: 12.5, reserveMS: reserve)
        }
        func body(_ packet: Object) -> String { (packet["payload"] as? [String:String])?["data"] ?? "" }
        let done = try preview(first, "idle"), active = try preview(end, "running"), final = try preview(end, "idle")
        let tests = try [
            body(preview(end, "waiting_approval")) == "4|89000|2571|101920|500|问 核对温度|",
            body(preview(end, "failed")) == "6|89000|2571|101920|500|问 核对温度|",
            body(preview(second, "idle")).hasSuffix("|问 核对温度|"),
            body(preview(first, "idle", failed: true)) == "0|0|2571|101920|500",
            body(preview(first, "idle", reserve: 89000)) == "0|0|0|0|0",
            body(preview([message("user", "换行\n和|分隔符", "a")], "running")).hasSuffix("|问 换行 和｜分隔符|"),
            body(preview([message("user", "secret-demo", "a")], "running")) == "3|89000|2571|101920|500",
            body(preview(first + [message("assistant", "一二三四五六七八九十甲乙丙丁", "a")], "idle")).hasSuffix("|答 一二三四五六七八九十甲…")
        ]
        precondition(tests.allSatisfy { $0 })
        account.showSummary = false
        let noSummary = try preview(end, "idle")
        precondition(body(noSummary) == "5|89000|2571|101920|500|问 核对温度|")
        account.showCard = false
        let noText = try preview(end, "idle")
        precondition(body(noText) == "7|89000|2571|101920|500")
        let packets = try [DashboardBridge.template(.aa), DashboardBridge.template(.scada), update(sample), done, active, final]
        for (index, request) in packets.enumerated() {
            let data = try DashboardBridge.frame(request, sequence: 128 + UInt32(index))
            print(data.map { String(format: "%02x", $0) }.joined())
        }
        account.showCard = true
        account.showSummary = true
        for data in try sessionReplay(binding: binding, account: account, monitor: monitor, date: date, rows: end) {
            print(data.map { String(format: "%02x", $0) }.joined())
        }
        // Separate fixture input from normal snapshots. This is never a network listener.
        if CommandLine.arguments.dropFirst() == ["--rapp-fixture"] {
            for tick in 0..<2 {
                guard let raw = readLine() else { throw DashboardBridge.Invalid.snapshot }
                let body = try DashboardBridge.update(raw, nowMS: now + Int64(tick * 2000 + 100))
                let bytes = try DashboardBridge.frame(body, sequence: UInt32(200 + tick))
                print(bytes.map { String(format: "%02x", $0) }.joined())
            }
            precondition(readLine() == nil)
        }
    }
}
