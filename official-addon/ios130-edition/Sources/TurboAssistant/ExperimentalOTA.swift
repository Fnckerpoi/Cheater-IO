import Foundation
import CryptoKit
import Combine

// Pinned to the two audited ZIPs at 8dd237b8cc27d98eb666fb8c2ca0845291fca899.
// Neither reference contains the later FPS-Agent dashboard bridge.
enum OTAImage: String, CaseIterable, Sendable {
    case lab = "T10813-CROWN2-R2"
    case stock = "T10813 原厂"
    static let base = "1.0.8.13"
    var size: Int { self == .lab ? 11379489 : 11344686 }
    var sha256: String {
        self == .lab ? "61caa1ba296079c35a6244429dd6bfaacd531b5b3f6767fad451313368bacbf0"
                     : "a5ec3bfdae446fdb7bdcdae1c1def7e13c3b76e903258297c02e8510741dccce"
    }

    struct Member: Sendable {
        let bytes: Int
        let hash: String
        init(_ bytes: Int, _ hash: String) { self.bytes = bytes; self.hash = hash }
    }

    var members: [String: Member] {
        var rows = [
            "OtaFileInfo.json": Member(4982, "005fc82eabe6e2ce883efeb0db56f8d844b56e0e84961491cc2dfce6cb170d38"),
            "hifi.bin": Member(1461920, "549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab"),
            "nand_09850848f765a178aeaed0dc7ecb6e12.dll": Member(287560, "d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f"),
            "nand_10cdf999907596622ddb53b0a3d4ac23.txt": Member(1, "6b86b273ff34fce19d6b804eff5a3f5747ada4eaa22f1d49c01e52ddb7875b4b"),
            "nand_2329a1ef7706aaadeaeeab20e9bea1af.bin": Member(114592, "8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d"),
            "nand_38cca9f1138bbd5a523d1516888e673e.rnp": Member(311360, "36904f5d9bc6e56a67651a29581d2d7fe26c2c080d4f64ff0822c1a405291d15"),
            "nand_41a5d806395d34c97b8f6d76ba7a22a7.bin": Member(34872, "484993b9c36d3efcdcc4ce673c62e9e4f6b403d62dbaba07ae6a5caec390b552"),
            "nand_4e5ad17dec523bd13d48e0063c7f1781.dll": Member(513132, "8c375d5681c9e69a27306de614372adfd82ba502c0cb7b535261caa40e52bad9"),
            "nand_532af0e73048eb5692b1c7397c692b00.bin": Member(1, "6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d"),
            "nand_586104c4065c07b45d80331facc56a3a.rnp": Member(903232, "6bde225e5a2079fb34f0202688ea4776bb2f327108919f16028e8ff675dbf3e7"),
            "nand_58b5de32ba93fed1b6c38a2813cd905a.bin": Member(480151, "2364b4bd4c844f07a498d5b5398c113c7529e9fc04670fceb0cd635b602c299b"),
            "nand_59e1d8e365ac2c29a834876edf9ada62.bin": Member(81988, "d0b0e100299f9e88cba571cdc5c8924b4f5530f04d48c8740cf71cd5f2deb578"),
            "nand_997e0f8d64fbc5e465c72dc637f6eb53.rnp": Member(224832, "12aa09696b18fdf5c150e7ef2d6a561ab850faf17c06115c1e8912d1d46d2a23"),
            "nand_b27a354ee4ff7e29aff6fdb3bdd0e8ba.bin": Member(5616, "6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f"),
            "nand_bc9b0d0f8119e868d7ccb239827b31fb.rnp": Member(334400, "8fb04667e263610e6bd6184f87fca63ad67de49c1e4a2a40942492f29f0387a0"),
            "nand_cd8b9eebc2fbdafba2d8e12e8441d977": Member(775556, "1765d21ff32beafda370606932193ec23efc68f501acf47bb35333ea39e5185f"),
            "nand_d70beb59d2e7da99e89418be2d14f13e.bin": Member(700738, "cad37fb96886cdfeffa6ea95e5e2837844e8274efd6870b2ce1995686d4ebf1b"),
            "nand_d7d52b8942f46328550b0da95c9b9ce8.bin": Member(613996, "180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b"),
            "nuttx_ap.bin": Member(9465368, "2a7183397ee4bdfe016af4e94b5685be27816dab6f6b84e8f24ca989683f363e"),
            "nuttx_apc1.bin": Member(1457120, "df00f6751dbb3b9f79fd45c874c0800f6e3cb4650885f55da1af6f67f0878a75"),
            "nuttx_bth.bin": Member(1279712, "c05513dc1b7045567ff583f261fcd01acc3d3d86c4534a2a3df55173c9dceed6"),
            "nuttx_ota.bin": Member(544324, "ec44994f4fba4a29650aef68bcf3e9b3ca47a75475aa52f6b2b4843406359857"),
            "pil_algo_vad_demo.dll": Member(433452, "62501c1ccee2f9987e8e98963835ae131d3604e9b3e8e1f9d443f69084dc1d63"),
            "smf.json": Member(24021, "ab7bb134ccda3b1ae9463956feb4f4af0157cee9fc56863787660e47d86301c4"),
        ]
        if self == .stock {
            rows["nuttx_ap.bin"] = Member(9381736, "3715502086e5f3289497989ae5242dca63d0195ca6438b86054415a30a303ea2")
            rows["OtaFileInfo.json"] = Member(4982, "f73e6179f25da9a05c03f54f8af1ffe624be4b67b208dfb141f6b58c6e0ad612")
        }
        return rows
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func identify(_ data: Data) throws -> OTAImage {
        guard let image = allCases.first(where: { $0.size == data.count }),
              digest(data) == image.sha256 else { throw OTAFailure.unrecognized }
        return image
    }
}

enum OTAFailure: String, LocalizedError {
    case unrecognized = "固件大小或 SHA-256 与已审核版本不符，已拒绝。"
    case file = "无法读取本地普通文件，请先下载到本机并重新选择。"
    case contents = "目录成员、大小或摘要不匹配，请选择同一 ZIP 完整解压后的目录。"
    case host = "当前宿主不在 586 研究版范围内。"
    case incompatible = "设备、底座或目标固件与当前通道不匹配。"
    case busy = "设备未连接、忙碌、电量低于 50% 或自动更新仍开启。"
    case unverified = "586 尚未接入经验证的 T10813 实验固件写入通道。"
    case noPackage = "请先选择已审核的实验包，原厂包仅供比对。"
    case expired = "预检已过期、设备变化或确认词不符，请重新预检。"
    case unresolved = "上次刷写结果待核对。请先确认设备重连和实际版本，禁止重复写入。"
    var errorDescription: String? { rawValue }
}

struct OTAPackage: Sendable {
    let image: OTAImage
    let data: Data
    fileprivate init(data: Data) throws {
        image = try OTAImage.identify(data)
        self.data = data
    }

    fileprivate static func readFile(_ url: URL, sizes: Set<Int>) throws -> Data {
        guard url.isFileURL else { throw OTAFailure.file }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw OTAFailure.file }
        guard let size = values.fileSize, sizes.contains(size) else { throw OTAFailure.unrecognized }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var result = Data()
        while result.count < size {
            try Task.checkCancellation()
            guard let part = try file.read(upToCount: min(131072, size - result.count)), !part.isEmpty else { throw OTAFailure.file }
            result.append(part)
        }
        guard (try file.read(upToCount: 1))?.isEmpty != false else { throw OTAFailure.unrecognized }
        return result
    }

    // Freeze bytes, not a security-scoped path that could later be replaced.
    static func load(_ url: URL) throws -> OTAPackage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try OTAPackage(data: readFile(url, sizes: Set(OTAImage.allCases.map(\.size))))
    }

}

// Review-only candidates cannot be represented by OTAImage or passed to OTAInstaller.
enum OTALocalArchive: Sendable {
    case reference(OTAPackage)
    case layout1
    case ececwxwv
    case t10822

    static let layoutName = "T10813-CROWN-R3-layout1"
    static let layoutSize = 11_382_975
    static let layoutHash = "3d6343ac75b41834ee969cdfeb550988789cc5e19b256d1caac71f0937d25dec"
    static let ececName = "CROWN-R3-ececwxwv"
    static let ececSize = 10_673_552
    static let ececHash = "3096f64ffc1593861e7e35f21bc3a6ce2d7fb100660e15cef8afda9591a38e27"
    static let reviewMessage = "R3 离线候选已识别，仅供本地比对。设备安装与故障恢复尚未验证。"
    static let t10822Name = "T10822-CROWN-R3-lab"
    static let t10822Size = 11_539_869
    static let t10822Hash = "33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1"
    static let t10822Members: [String: OTAImage.Member] = [
        "OtaFileInfo.json": .init(4982, "1e068bb15eeff8ed4a3f2e871592966caa77075dcd1682503d7381bf802d0363"),
        "hifi.bin": .init(1463608, "1b9c27e08ce685ac175432a40d257cf4e8fdffb57e229994a11a9a2b64cd48b5"),
        "nand_09850848f765a178aeaed0dc7ecb6e12.dll": .init(287560, "d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f"),
        "nand_10cdf999907596622ddb53b0a3d4ac23.txt": .init(1, "6b86b273ff34fce19d6b804eff5a3f5747ada4eaa22f1d49c01e52ddb7875b4b"),
        "nand_2329a1ef7706aaadeaeeab20e9bea1af.bin": .init(114592, "8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d"),
        "nand_38cca9f1138bbd5a523d1516888e673e.rnp": .init(345152, "1c6762ebac8678179a91d4141980f99483b29663666721b7a77dfbfa1fb9315f"),
        "nand_41a5d806395d34c97b8f6d76ba7a22a7.bin": .init(34872, "484993b9c36d3efcdcc4ce673c62e9e4f6b403d62dbaba07ae6a5caec390b552"),
        "nand_4e5ad17dec523bd13d48e0063c7f1781.dll": .init(513132, "8c375d5681c9e69a27306de614372adfd82ba502c0cb7b535261caa40e52bad9"),
        "nand_532af0e73048eb5692b1c7397c692b00.bin": .init(1, "6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d"),
        "nand_586104c4065c07b45d80331facc56a3a.rnp": .init(917056, "603d147fe86fa7ff98f6e88672819004219e0d61e63a0c203712c6885bc91ba3"),
        "nand_58b5de32ba93fed1b6c38a2813cd905a.bin": .init(480151, "2364b4bd4c844f07a498d5b5398c113c7529e9fc04670fceb0cd635b602c299b"),
        "nand_59e1d8e365ac2c29a834876edf9ada62.bin": .init(81988, "d0b0e100299f9e88cba571cdc5c8924b4f5530f04d48c8740cf71cd5f2deb578"),
        "nand_997e0f8d64fbc5e465c72dc637f6eb53.rnp": .init(259136, "44a79cc699801a4efe8ca26f6501b5c812c3ae0219dccddd120451844819e182"),
        "nand_b27a354ee4ff7e29aff6fdb3bdd0e8ba.bin": .init(5616, "6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f"),
        "nand_bc9b0d0f8119e868d7ccb239827b31fb.rnp": .init(370752, "aecd2f89b66fb3abc0c565dc93065b6bfde81fb8af980fdf0a784887f0d60c15"),
        "nand_cd8b9eebc2fbdafba2d8e12e8441d977": .init(775556, "1765d21ff32beafda370606932193ec23efc68f501acf47bb35333ea39e5185f"),
        "nand_d70beb59d2e7da99e89418be2d14f13e.bin": .init(700738, "cad37fb96886cdfeffa6ea95e5e2837844e8274efd6870b2ce1995686d4ebf1b"),
        "nand_d7d52b8942f46328550b0da95c9b9ce8.bin": .init(613996, "180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b"),
        "nuttx_ap.bin": .init(9560904, "cef861f8d24746f9173618c2c98ca1549db35d20145fe0c7ad36dd7c33958bde"),
        "nuttx_apc1.bin": .init(1483352, "6bd0024a45055e4375a6c0f456ed2f206b7cf3b8f6e079ca7bc3ace14ab64ecd"),
        "nuttx_bth.bin": .init(1335184, "12e6c258cfab58b2fe23d6c488a518d9f32fa35a6c88ed1168152560a6ab03d8"),
        "nuttx_ota.bin": .init(544324, "f8dfe4a6944adf7a1539592537686572402928744722a65b1369d940d5993da0"),
        "pil_algo_vad_demo.dll": .init(433452, "872e5c1d3f6e0b7ec026b05cc59983ee298908efe73541c909d06affb3039bc4"),
        "smf.json": .init(24021, "ab7bb134ccda3b1ae9463956feb4f4af0157cee9fc56863787660e47d86301c4"),
    ]

    var package: OTAPackage? {
        if case .reference(let value) = self { return value }
        return nil
    }
    var isReviewOnly: Bool {
        if case .reference = self { return false }
        return true
    }
    var name: String {
        switch self {
        case .reference(let package): return package.image.rawValue
        case .layout1: return Self.layoutName
        case .ececwxwv: return Self.ececName
        case .t10822: return Self.t10822Name
        }
    }
    var size: Int {
        switch self {
        case .reference(let package): return package.data.count
        case .layout1: return Self.layoutSize
        case .ececwxwv: return Self.ececSize
        case .t10822: return Self.t10822Size
        }
    }
    var sha256: String {
        switch self {
        case .reference(let package): return package.image.sha256
        case .layout1: return Self.layoutHash
        case .ececwxwv: return Self.ececHash
        case .t10822: return Self.t10822Hash
        }
    }
    var members: [String: OTAImage.Member] {
        switch self {
        case .reference(let package):
            return package.image.members
        case .layout1:
            var rows = OTAImage.lab.members
            rows["nuttx_ap.bin"] = .init(9470088, "5a9cae510fcd2937c6ef532a02f62ad75dc1d42825b9ddc2f37f1f2adae89e4a")
            rows["OtaFileInfo.json"] = .init(4982, "cce8f5614b692a00fd45a1efb4c1c6fecbdce31bc54d7dd95bb3dc8ca0da4b1f")
            return rows
        case .ececwxwv:
            return [
                "OtaFileInfo.json": .init(3554, "19557c802672afbf469c79db5037936a7a3703f8b568b616bf5e711967d2cc9c"),
                "amap_rtos_sdk": .init(775548, "a14c47776864b5786bf61e4c37e159259c8d7c9b94ad6664e4526eadc445574a"),
                "bt_controller.bin": .init(613996, "180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b"),
                "cb_fw_venus.bin": .init(114592, "8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d"),
                "com.rayneo.gold_miner.rnp": .init(261696, "a3d9eaad28b2685f2b8a5a1e61eb815ac51e322fcd8692ef08df30ebf75087c7"),
                "com.rayneo.mini_block.rnp": .init(175680, "90ac95306e95fad36a7e102db5c34203f1dc871689db24bf546ba8a3f5f269a2"),
                "com.rayneo.virtual_pet.rnp": .init(284224, "e882ff9ae73380f92723cc918a1af0ed3e398e0332b7c0ece612f8be63567e8b"),
                "fac_test_img.bin": .init(1821552, "18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb"),
                "images.bin": .init(450307, "7dbcdb1ea6d299e22d162b83090425490cdbf5539334faefbbc3055bbd0cf820"),
                "lotties.bin": .init(757200, "1a8df3b76a77d306f77e323b539f8531d99a52173634bacedca5c0e497b6b537"),
                "nuttx_ap.bin": .init(9402376, "320d910c37fae46d537929fbdaf99fa58cc6e37640a5a655c3d0c2e073010960"),
                "nuttx_apc1.bin": .init(1443144, "9ab171cfffeaaa1a3f2bbad1e754cfaf62b78778e3ae94283426e1b7a80d7184"),
                "nuttx_audio.bin": .init(1461920, "549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab"),
                "nuttx_bth.bin": .init(1279220, "854278b7808d7b3f76147ea29e23b0d92186fb81e427590a916ca312f63c697b"),
                "nuttx_ota.bin": .init(537364, "51c0b72e186474a629dc4279a3a92d28f3fd574818cd6abea6a753f684d1e4e2"),
                "ota_installer_progress.bin": .init(5616, "6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f"),
                "pil_algo_up_demo_nand.dll": .init(504388, "e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2"),
                "pil_algo_vad_demo.dll": .init(433452, "73aefde9d0b7ef83453ba3c6b8491cc6df2393399fdd901ecd6ff5ff85012f61"),
                "pil_algo_wakeup_dll_nand.dll": .init(287560, "d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f"),
                "smf.json": .init(23556, "43998e7acf06c8f9bc39635655d79120b7061a46f7b23f791f8699536f81836d"),
            ]
        case .t10822:
            return Self.t10822Members
        }
    }

    static func load(_ url: URL) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let allowed = Set(OTAImage.allCases.map { $0.size })
            .union([layoutSize, ececSize, t10822Size])
        let data = try OTAPackage.readFile(url, sizes: allowed)
        if data.count == layoutSize {
            guard OTAImage.digest(data) == layoutHash else { throw OTAFailure.unrecognized }
            return .layout1
        }
        if data.count == ececSize {
            guard OTAImage.digest(data) == ececHash else { throw OTAFailure.unrecognized }
            return .ececwxwv
        }
        if data.count == t10822Size {
            guard OTAImage.digest(data) == t10822Hash else { throw OTAFailure.unrecognized }
            return .t10822
        }
        return .reference(try OTAPackage(data: data))
    }

    func verifyFolder(_ dir: URL) throws {
        let scoped = dir.startAccessingSecurityScopedResource()
        defer { if scoped { dir.stopAccessingSecurityScopedResource() } }
        let flags = try dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard dir.isFileURL, flags.isDirectory == true, flags.isSymbolicLink != true else { throw OTAFailure.contents }
        let entries = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let expected = members
        guard entries.count == expected.count, Set(entries.map(\.lastPathComponent)) == Set(expected.keys) else { throw OTAFailure.contents }
        for url in entries {
            guard let row = expected[url.lastPathComponent],
                  let bytes = try? OTAPackage.readFile(url, sizes: [row.bytes]),
                  OTAImage.digest(bytes) == row.hash else { throw OTAFailure.contents }
        }
    }
}

struct OTADevice: Equatable {
    let id: String
    let base: String
    let targetSHA256: String
    let battery: Int
    let connected, idle, automaticUpdatesOff: Bool

    func validate(for image: OTAImage) throws {
        guard image == .lab, !id.isEmpty, base == OTAImage.base, targetSHA256 == image.sha256 else {
            throw OTAFailure.incompatible
        }
        guard connected, idle, automaticUpdatesOff, (50...100).contains(battery) else { throw OTAFailure.busy }
    }
}

// Production registration requires a verified host driver. The test driver is never linked into the app.
@MainActor protocol OTAInstaller {
    func inspectDevice(for image: OTAImage) async throws -> OTADevice
    func install(_ package: OTAPackage, on device: OTADevice, progress: @escaping @MainActor (Double) -> Void) async throws
    func readBack(deviceID: String) async throws -> OTAReceipt
}

struct OTAReceipt {
    let deviceID: String
    let imageSHA256: String
    let reconnected, confirmed, idle: Bool
}

@MainActor final class ExperimentalOTA: ObservableObject {
    enum Phase: Equatable { case empty, reading, verified, checking, armed, sending, needsReadback, complete }
    @Published private(set) var phase = Phase.empty
    @Published private(set) var archive: OTALocalArchive?
    var package: OTAPackage? { archive?.package }
    var isReviewOnly: Bool { archive?.isReviewOnly ?? false }
    @Published private(set) var device: OTADevice?
    @Published private(set) var checkedFolder = false
    @Published private(set) var fraction = 0.0
    @Published private(set) var message = "选择 ZIP 后在手机本地校验，不会自动下载或写入。"
    private let installer: OTAInstaller?
    private let preferences: UserDefaults
    private let host: () -> Bool
    private let uptime: () -> TimeInterval
    private var expires = 0.0
    private var epoch = 0
    private static let journal = "cheater.ota586.unresolved.v1"
    var hasDriver: Bool { installer != nil }
    var editable: Bool { [.empty, .verified, .complete].contains(phase) }

    init(installer: OTAInstaller? = nil, preferences: UserDefaults = .standard,
         host: @escaping () -> Bool = { Host523Identity.isResearch586(Bundle.main.infoDictionary ?? [:]) },
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.installer = installer
        self.preferences = preferences
        self.host = host
        self.uptime = uptime
        if preferences.object(forKey: Self.journal) != nil {
            phase = .needsReadback
            message = OTAFailure.unresolved.rawValue
        }
    }

    func reset() {
        guard editable else { return }
        archive = nil; device = nil; checkedFolder = false; fraction = 0
        phase = .empty; message = "已清除本次选择，原文件保留。"
    }

    func select(_ url: URL, folder: Bool = false) async {
        guard editable else { return }
        guard host() else { message = OTAFailure.host.rawValue; return }
        if !folder { reset() }
        checkedFolder = false
        let existing = archive
        phase = .reading
        do {
            if folder {
                guard let existing else { throw OTAFailure.noPackage }
                try await Task.detached { try existing.verifyFolder(url) }.value
                checkedFolder = true
                message = "\(existing.members.count) 个成员均匹配，包括清单和 \(existing.members.count - 1) 个载荷。"
            } else {
                let loaded = try await Task.detached { try OTALocalArchive.load(url) }.value
                archive = loaded
                switch loaded {
                case .layout1, .ececwxwv, .t10822: message = OTALocalArchive.reviewMessage
                case .reference(let item):
                    message = item.image == .lab ? "实验包 SHA-256 匹配，尚未写入。" : "原厂包已识别，仅供比对。"
                }
            }
        } catch { message = (error as? OTAFailure)?.rawValue ?? OTAFailure.file.rawValue }
        phase = archive == nil ? .empty : .verified
    }

    func revoke() {
        guard phase == .armed || phase == .checking else { return }
        epoch += 1; expires = 0; device = nil; phase = .verified
        message = "已取消本次授权。"
    }

    func preflight() async {
        guard phase == .verified else { return }
        guard let package, package.image == .lab else {
            message = isReviewOnly ? OTALocalArchive.reviewMessage : OTAFailure.noPackage.rawValue
            return
        }
        guard let installer else { message = OTAFailure.unverified.rawValue; return }
        guard host() else { message = OTAFailure.host.rawValue; return }
        phase = .checking
        let ticket = epoch
        do {
            let target = try await installer.inspectDevice(for: package.image)
            guard epoch == ticket else { return }
            try target.validate(for: package.image)
            device = target; expires = uptime() + 120; phase = .armed
            message = "预检通过。请在 120 秒内核对设备并确认一次刷写。"
        } catch {
            guard epoch == ticket else { return }
            phase = .verified; message = (error as? OTAFailure)?.rawValue ?? "读取设备状态失败。"
        }
    }

    func start(confirmation: String) async {
        guard phase == .armed, let package, package.image == .lab, let installer, let device else { return }
        guard host(), confirmation == package.image.rawValue, uptime() < expires else {
            revoke(); message = OTAFailure.expired.rawValue; return
        }
        phase = .checking
        let ticket = epoch
        do {
            let current = try await installer.inspectDevice(for: package.image)
            guard epoch == ticket else { return }
            try current.validate(for: package.image)
            guard current.id == device.id, uptime() < expires, host(), !Task.isCancelled else { throw OTAFailure.expired }
            guard preferences.object(forKey: Self.journal) == nil else {
                phase = .needsReadback; message = OTAFailure.unresolved.rawValue; return
            }
            preferences.set(current.id, forKey: Self.journal)
            phase = .sending; message = "正在传输。请保持手机前台和眼镜供电，切勿断开。"
            try await installer.install(package, on: current) { [weak self] value in
                guard let self, self.epoch == ticket, self.phase == .sending, value.isFinite else { return }
                self.fraction = min(1, max(self.fraction, value))
            }
            phase = .needsReadback
            message = "传输结束，等眼镜重启并重连后核对结果。"
        } catch {
            guard epoch == ticket else { return }
            if phase == .sending { phase = .needsReadback; message = OTAFailure.unresolved.rawValue }
            else { revoke(); message = (error as? OTAFailure)?.rawValue ?? "设备复查失败。" }
        }
    }

    func confirmResult() async {
        guard phase == .needsReadback, host(), let installer,
              let id = preferences.string(forKey: Self.journal) else { return }
        guard let receipt = try? await installer.readBack(deviceID: id), receipt.deviceID == id,
              receipt.imageSHA256 == OTAImage.lab.sha256, receipt.reconnected, receipt.confirmed, receipt.idle,
              phase == .needsReadback, preferences.string(forKey: Self.journal) == id else { return }
        preferences.removeObject(forKey: Self.journal)
        epoch += 1; phase = .complete; message = "已确认同一设备重连、固件匹配且运行正常。"
    }
}
