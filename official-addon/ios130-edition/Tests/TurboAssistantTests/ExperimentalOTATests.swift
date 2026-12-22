import Foundation
import Testing
@testable import TurboAssistant

@MainActor private final class FixtureInstaller: OTAInstaller {
    var target = OTADevice(id: "fixture", base: OTAImage.base, targetSHA256: OTAImage.lab.sha256,
                          battery: 80, connected: true, idle: true, automaticUpdatesOff: true)
    var calls = 0
    var inspections = 0
    var readbacks = 0
    var interruption = false
    var confirmed = false
    func inspectDevice(for image: OTAImage) async throws -> OTADevice { inspections += 1; return target }
    func install(_ package: OTAPackage, on device: OTADevice, progress: @escaping @MainActor (Double) -> Void) async throws {
        #expect(package.image == .lab && package.data.count == OTAImage.lab.size)
        calls += 1
        progress(0.25); progress(0.1); progress(1)
        if interruption { throw URLError(.networkConnectionLost) }
    }
    func readBack(deviceID: String) async throws -> OTAReceipt {
        readbacks += 1
        return OTAReceipt(deviceID: target.id, imageSHA256: target.targetSHA256, reconnected: true, confirmed: confirmed, idle: true)
    }
}

@Suite @MainActor struct ExperimentalOTATests {
    @Test func archiveAndDeviceChecks() throws {
        #expect(OTAImage.lab.members.count == 24)
        #expect(OTAImage.stock.members.count == 24)
        #expect(OTAImage.lab.members.filter { OTAImage.stock.members[$0.key]?.hash != $0.value.hash }.count == 2)
        #expect(throws: OTAFailure.self) { try OTAImage.identify(Data()) }
        #expect(throws: OTAFailure.self) { try OTAImage.identify(Data(count: OTAImage.lab.size)) }
        let driver = FixtureInstaller()
        try driver.target.validate(for: .lab)
        #expect(throws: OTAFailure.self) { try driver.target.validate(for: .stock) }
        for i in 0..<7 {
            let d = OTADevice(id: i == 0 ? "" : "test", base: i == 1 ? "wrong" : OTAImage.base,
                targetSHA256: i == 2 ? OTAImage.stock.sha256 : OTAImage.lab.sha256, battery: i == 3 ? 49 : 50,
                connected: i != 4, idle: i != 5, automaticUpdatesOff: i != 6)
            #expect(throws: OTAFailure.self) { try d.validate(for: .lab) }
        }
    }

    @Test func wrongHostCannotImport() async {
        let model = ExperimentalOTA(host: { false })
        await model.select(URL(fileURLWithPath: "/unavailable.zip"))
        #expect(model.phase == .empty && model.message == OTAFailure.host.rawValue && !model.hasDriver)
    }

    @Test func reviewOnlyIdentityIsSeparateFromInstaller() throws {
        let review = OTALocalArchive.layout1
        #expect(review.package == nil && review.members.count == 24)
        let candidate = OTALocalArchive.ececwxwv
        #expect(candidate.isReviewOnly && candidate.package == nil && candidate.members.count == 20)
        #expect(OTAImage.allCases.allSatisfy { $0.size != candidate.size && $0.sha256 != candidate.sha256 })
        #expect(OTAImage.allCases.allSatisfy { $0.size != review.size && $0.sha256 != review.sha256 })
        let changed = review.members.filter { OTAImage.lab.members[$0.key]?.hash != $0.value.hash }
        #expect(Set(changed.keys) == ["nuttx_ap.bin", "OtaFileInfo.json"])
        #expect(throws: OTAFailure.self) { try OTAImage.identify(Data(count: review.size)) }
    }

    #if os(macOS)
    private func unpackReviewArchive(_ archive: URL, to folder: URL) throws {
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", archive.path, "-d", folder.path]
        try unzip.run()
        unzip.waitUntilExit()
        try #require(unzip.terminationReason == .exit && unzip.terminationStatus == 0)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHEATER_OTA_STOCK"] != nil))
    func stockComparisonDoesNotStartRecovery() async throws {
        let zip = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CHEATER_OTA_STOCK"]))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try unpackReviewArchive(zip, to: folder)
        let driver = FixtureInstaller()
        let model = ExperimentalOTA(installer: driver, host: { true })
        await model.select(zip)
        try #require(model.package?.image == .stock)
        await model.select(folder, folder: true)
        #expect(model.checkedFolder)
        await model.preflight()
        await model.start(confirmation: OTAImage.stock.rawValue)
        #expect(model.phase == .verified && model.device == nil)
        #expect(driver.inspections == 0 && driver.calls == 0 && driver.readbacks == 0)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHEATER_OTA_ECEC"] != nil))
    func ececCandidateAndFolderCannotReachDriver() async throws {
        let candidate = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CHEATER_OTA_ECEC"]))
        let data = try Data(contentsOf: candidate)
        let archive = try OTALocalArchive.load(candidate)
        #expect(archive.name == OTALocalArchive.ececName && archive.size == data.count)
        #expect(archive.sha256 == OTAImage.digest(data) && archive.members.count == 20)
        #expect(archive.isReviewOnly && archive.package == nil)
        #expect(throws: OTAFailure.self) { try OTAImage.identify(data) }
        #expect(throws: OTAFailure.self) { try OTAPackage.load(candidate) }

        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("cheater-ota-review-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let folder = root.appendingPathComponent("contents", isDirectory: true)
        try unpackReviewArchive(candidate, to: folder)

        let suite = UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let driver = FixtureInstaller()
        let model = ExperimentalOTA(installer: driver, preferences: preferences, host: { true })
        await model.select(candidate)
        #expect(model.phase == .verified && model.isReviewOnly && model.package == nil)
        await model.select(folder, folder: true)
        #expect(model.checkedFolder && model.message == "20 个成员均匹配，包括清单和 19 个载荷。")
        await model.preflight()
        await model.start(confirmation: OTAImage.lab.rawValue)
        await model.start(confirmation: OTALocalArchive.ececName)
        await model.confirmResult()
        #expect(model.phase == .verified && model.message == OTALocalArchive.reviewMessage && model.device == nil)
        #expect(driver.inspections == 0 && driver.calls == 0 && driver.readbacks == 0)

        let manifest = folder.appendingPathComponent("OtaFileInfo.json")
        let original = try Data(contentsOf: manifest)
        var changed = original
        changed[0] ^= 1
        try changed.write(to: manifest)
        await model.select(folder, folder: true)
        #expect(!model.checkedFolder && model.message == OTAFailure.contents.rawValue)
        try original.write(to: manifest)

        let extra = folder.appendingPathComponent("unexpected.bin")
        try Data([1]).write(to: extra)
        await model.select(folder, folder: true)
        #expect(!model.checkedFolder && model.message == OTAFailure.contents.rawValue)
        try files.removeItem(at: extra)
        try files.removeItem(at: manifest)
        await model.select(folder, folder: true)
        #expect(!model.checkedFolder && model.message == OTAFailure.contents.rawValue)

        let outside = root.appendingPathComponent("manifest-copy.json")
        try original.write(to: outside)
        try files.createSymbolicLink(at: manifest, withDestinationURL: outside)
        await model.select(folder, folder: true)
        #expect(!model.checkedFolder && model.message == OTAFailure.contents.rawValue)
        await model.preflight()
        await model.start(confirmation: OTAImage.lab.rawValue)
        await model.start(confirmation: OTALocalArchive.ececName)
        await model.confirmResult()
        #expect(model.phase == .verified && model.message == OTALocalArchive.reviewMessage && model.device == nil)
        #expect(driver.inspections == 0 && driver.calls == 0 && driver.readbacks == 0)

        var altered = data
        altered[altered.count / 2] ^= 1
        let bad = root.appendingPathComponent("altered.zip")
        try altered.write(to: bad, options: .withoutOverwriting)
        await model.select(bad)
        #expect(model.phase == .empty && model.archive == nil && model.message == OTAFailure.unrecognized.rawValue)
        #expect(driver.inspections == 0 && driver.calls == 0 && driver.readbacks == 0)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHEATER_OTA_LAYOUT1"] != nil))
    func layout1StillReports24Members() async throws {
        let candidate = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CHEATER_OTA_LAYOUT1"]))
        let archive = try OTALocalArchive.load(candidate)
        #expect(archive.name == OTALocalArchive.layoutName && archive.members.count == 24)
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("cheater-ota-review-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let folder = root.appendingPathComponent("contents", isDirectory: true)
        try unpackReviewArchive(candidate, to: folder)
        let suite = UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let driver = FixtureInstaller()
        let model = ExperimentalOTA(installer: driver, preferences: preferences, host: { true })
        await model.select(candidate)
        await model.select(folder, folder: true)
        #expect(model.isReviewOnly && model.package == nil && model.checkedFolder)
        #expect(model.message == "24 个成员均匹配，包括清单和 23 个载荷。")
        await model.preflight()
        await model.start(confirmation: OTALocalArchive.layoutName)
        #expect(driver.inspections == 0 && driver.calls == 0 && driver.readbacks == 0)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHEATER_OTA_R3"] != nil))
    func actualCandidateCannotReachDriver() async throws {
        let env = ProcessInfo.processInfo.environment
        let url = URL(fileURLWithPath: try #require(env["CHEATER_OTA_R3"]))
        let folder = URL(fileURLWithPath: try #require(env["CHEATER_OTA_R3_FOLDER"]))
        let lab = URL(fileURLWithPath: try #require(env["CHEATER_OTA_LAB"]))
        let labFolder = URL(fileURLWithPath: try #require(env["CHEATER_OTA_FOLDER"]))
        let data = try Data(contentsOf: url)
        #expect(throws: OTAFailure.self) { try OTAImage.identify(data) }
        #expect(throws: OTAFailure.self) { try OTAPackage.load(url) }
        let suite = UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let driver = FixtureInstaller()
        let model = ExperimentalOTA(installer: driver, preferences: preferences, host: { true })
        await model.select(lab)
        #expect(model.package?.image == .lab)
        await model.select(url)
        #expect(model.isReviewOnly && model.package == nil && model.phase == .verified)
        #expect(model.archive?.name == "T10813-CROWN-R3-layout1")
        #expect(model.archive?.sha256 == OTAImage.digest(data) && model.archive?.size == data.count)
        await model.select(folder, folder: true)
        #expect(model.checkedFolder && model.isReviewOnly)
        await model.select(labFolder, folder: true)
        #expect(!model.checkedFolder && model.isReviewOnly && model.package == nil)
        await model.preflight()
        await model.start(confirmation: OTAImage.lab.rawValue)
        await model.start(confirmation: OTALocalArchive.layoutName)
        #expect(model.message == OTALocalArchive.reviewMessage && model.device == nil)
        #expect(driver.inspections == 0 && driver.calls == 0)
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        var altered = data
        altered[altered.count / 2] ^= 1
        try altered.write(to: bad, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: bad) }
        await model.select(bad)
        #expect(model.phase == .empty && model.archive == nil && !model.checkedFolder)
        #expect(model.message == OTAFailure.unrecognized.rawValue)
        await model.select(url)
        await model.select(lab)
        #expect(!model.isReviewOnly && model.package?.image == .lab && !model.checkedFolder)
        await model.select(folder, folder: true)
        #expect(!model.checkedFolder)
        model.reset()
        #expect(model.archive == nil && model.phase == .empty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHEATER_OTA_T10822"] != nil))
    func t10822CandidateRemainsReviewOnly() async throws {
        let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CHEATER_OTA_T10822"]))
        let data = try Data(contentsOf: url)
        let archive = try OTALocalArchive.load(url)
        #expect(archive.name == OTALocalArchive.t10822Name && archive.size == data.count)
        #expect(archive.sha256 == OTAImage.digest(data) && archive.members.count == 24)
        #expect(archive.members["nuttx_ap.bin"]?.hash == "cef861f8d24746f9173618c2c98ca1549db35d20145fe0c7ad36dd7c33958bde")
        #expect(archive.isReviewOnly && archive.package == nil)
        #expect(throws: OTAFailure.self) { try OTAImage.identify(data) }
        #expect(throws: OTAFailure.self) { try OTAPackage.load(url) }
        let driver = FixtureInstaller()
        let model = ExperimentalOTA(installer: driver, host: { true })
        await model.select(url)
        #expect(model.phase == .verified && model.isReviewOnly && model.package == nil)
        await model.preflight()
        await model.start(confirmation: OTALocalArchive.t10822Name)
        #expect(driver.inspections == 0 && driver.calls == 0 && driver.readbacks == 0)
        #expect(model.phase == .verified && model.message == OTALocalArchive.reviewMessage)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHEATER_OTA_LAB"] != nil))
    func auditedArchivesAndSingleUse() async throws {
        let env = ProcessInfo.processInfo.environment
        let lab = URL(fileURLWithPath: try #require(env["CHEATER_OTA_LAB"]))
        let stock = URL(fileURLWithPath: try #require(env["CHEATER_OTA_STOCK"]))
        let folder = URL(fileURLWithPath: try #require(env["CHEATER_OTA_FOLDER"]))
        let suite = UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let driver = FixtureInstaller()
        var clock: TimeInterval = 20
        let model = ExperimentalOTA(installer: driver, preferences: preferences, host: { true }, uptime: { clock })
        await model.select(stock)
        #expect(model.package?.image == .stock)
        await model.preflight()
        #expect(model.phase == .verified && model.device == nil)
        await model.select(folder, folder: true)
        #expect(!model.checkedFolder)
        await model.select(lab)
        #expect(model.package?.image == .lab)
        await model.select(folder, folder: true)
        #expect(model.checkedFolder)
        let locked = ExperimentalOTA(preferences: preferences, host: { true })
        await locked.select(lab)
        await locked.preflight()
        #expect(locked.phase == .verified && locked.message == OTAFailure.unverified.rawValue)
        await model.preflight()
        #expect(model.phase == .armed)
        clock += 120
        await model.start(confirmation: OTAImage.lab.rawValue)
        #expect(model.phase == .verified && driver.calls == 0)
        await model.preflight()
        await model.start(confirmation: "wrong")
        #expect(model.phase == .verified && driver.calls == 0)
        let target = driver.target
        await model.preflight()
        driver.target = OTADevice(id: "different", base: OTAImage.base, targetSHA256: target.targetSHA256,
                                  battery: 80, connected: true, idle: true, automaticUpdatesOff: true)
        await model.start(confirmation: OTAImage.lab.rawValue)
        #expect(model.phase == .verified && driver.calls == 0)
        driver.target = target
        await model.preflight()
        await model.start(confirmation: OTAImage.lab.rawValue)
        #expect(model.phase == .needsReadback && model.fraction == 1 && driver.calls == 1)
        await model.start(confirmation: OTAImage.lab.rawValue)
        await model.confirmResult()
        #expect(model.phase == .needsReadback && driver.calls == 1)
        let reopened = ExperimentalOTA(installer: driver, preferences: preferences, host: { true })
        #expect(reopened.phase == .needsReadback)
        driver.confirmed = true
        await reopened.confirmResult()
        #expect(reopened.phase == .complete)
        await reopened.select(lab)
        await reopened.preflight()
        driver.interruption = true
        await reopened.start(confirmation: OTAImage.lab.rawValue)
        reopened.reset()
        #expect(reopened.phase == .needsReadback && driver.calls == 2)
    }
    #endif
}
