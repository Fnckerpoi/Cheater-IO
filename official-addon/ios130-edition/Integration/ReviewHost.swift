// Build only as a separate command-line test target. No connection to a device.
import Foundation

@main struct ReviewHost {
    enum Failure: Error { case arguments, recognition, contents, isolation, reset }

    @MainActor static func main() async throws {
        guard (4...5).contains(CommandLine.arguments.count) else { throw Failure.arguments }
        let files = CommandLine.arguments[1...3].map { URL(fileURLWithPath: $0) }
        let expectedHash = CommandLine.arguments.count == 5 ? CommandLine.arguments[4] : OTALocalArchive.layoutHash
        let suite = UUID().uuidString
        guard let preferences = UserDefaults(suiteName: suite) else { throw Failure.arguments }
        defer { preferences.removePersistentDomain(forName: suite) }
        let model = ExperimentalOTA(preferences: preferences, host: { true })
        await model.select(files[0])
        guard let archive = model.archive, model.phase == .verified, model.isReviewOnly, !model.hasDriver,
              archive.sha256 == expectedHash, model.package == nil else {
            throw Failure.recognition
        }
        await model.select(files[1], folder: true)
        guard model.checkedFolder, model.isReviewOnly else { throw Failure.contents }
        await model.select(files[2], folder: true)
        guard !model.checkedFolder, model.message == OTAFailure.contents.rawValue else { throw Failure.contents }
        await model.preflight()
        await model.start(confirmation: archive.name)
        guard model.phase == .verified, model.message == OTALocalArchive.reviewMessage,
              model.package == nil, model.device == nil, model.fraction == 0 else { throw Failure.isolation }
        model.reset()
        guard model.phase == .empty, model.archive == nil, !model.checkedFolder else { throw Failure.reset }
        print("R3 read-only: ZIP identified, \(archive.members.count) members verified, other folder rejected, no installation, reset passed")
    }
}
