import Foundation

@main struct WriteProbeHost {
    @MainActor static func main() async throws {
        // Supply credentials only to the test runner over an anonymous pipe.
        var info = stat()
        guard fstat(STDOUT_FILENO, &info) == 0,
              [S_IFIFO, S_IFSOCK].contains(info.st_mode & S_IFMT) else { exit(2) }
        let probe = R3WriteProbe(allowed: { true })
        for round in 0..<4 {
            probe.enable()
            for _ in 0..<250 where probe.pairing == nil { try await Task.sleep(for: .milliseconds(20)) }
            guard let pair = probe.pairing else { exit(3) }
            if round == 0 {
                probe.revoke()
                guard !probe.running, probe.pairing == nil else { exit(4) }
            }
            FileHandle.standardOutput.write(Data((pair + "\n").utf8))
            if round == 1 || round == 2 {
                for _ in 0..<600 where probe.accepted == 0 { try await Task.sleep(for: .milliseconds(20)) }
                guard probe.running && probe.accepted == 1 else { exit(6) }
                // The runner holds the second client timer until the next grant is ready.
                try await Task.sleep(for: .milliseconds(150))
                probe.revoke()
                guard probe.accepted == 1 && !probe.running && probe.pairing == nil && probe.lastCompleted == nil else { exit(7) }
            }
        }
        for _ in 0..<750 where probe.running { try await Task.sleep(for: .milliseconds(20)) }
        guard probe.accepted == 2, probe.pairing == nil, !probe.running,
              let previous = probe.lastCompleted else { exit(5) }
        probe.enable()
        guard probe.accepted == 0, probe.running, probe.lastCompleted == previous else { exit(9) }
        probe.revoke()
        guard !probe.running, probe.pairing == nil, probe.lastCompleted == previous else { exit(10) }
        probe.clearReceipt()
        guard probe.lastCompleted == nil else { exit(11) }
    }
}
