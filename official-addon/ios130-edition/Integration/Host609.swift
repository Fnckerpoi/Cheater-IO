import Foundation

/// Inspect a 609 bundle without loading its code or creating a Bluetooth session.
struct Host609: Encodable {
    private static let originalID = "com.rayneo.venus.pub"
    static let projectID = "com.duriea.CheaterIO"
    let projectBundleID = Host609.projectID
    let bundleID: String
    let version: String
    let build: String
    let minimumOS: String
    let rayneoNet: String
    let bluetoothCentral: Bool
    let externalAccessory: Bool

    enum Failure: Error { case invalidPlist, wrongHost, wrongTransport, missingCapability }

    private static func metadata(_ root: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: root.appendingPathComponent("Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw Failure.invalidPlist }
        return info
    }

    static func inspect(_ root: URL) throws -> Self {
        try inspect(root, expectedID: projectID)
    }

    #if os(macOS)
    static func inspectOriginal(_ root: URL) throws -> Self {
        try inspect(root, expectedID: originalID)
    }
    #endif

    private static func inspect(_ root: URL, expectedID: String) throws -> Self {
        let info = try metadata(root)
        guard let id = info["CFBundleIdentifier"] as? String, id == expectedID,
              let version = info["CFBundleShortVersionString"] as? String, version == "1.1.5",
              let build = info["CFBundleVersion"] as? String, build == "609",
              let minimum = info["MinimumOSVersion"] as? String, minimum == "16.0",
              info["CFBundleExecutable"] as? String == "Runner",
              info["CFBundleSupportedPlatforms"] as? [String] == ["iPhoneOS"],
              info["UIDeviceFamily"] as? [Int] == [1],
              info["UIRequiredDeviceCapabilities"] as? [String] == ["arm64"]
        else { throw Failure.wrongHost }

        let framework = root.appendingPathComponent("Frameworks/RayneoNet.framework")
        let net = try metadata(framework)
        guard net["CFBundleIdentifier"] as? String == "org.cocoapods.RayneoNet",
              net["CFBundleExecutable"] as? String == "RayneoNet",
              let transport = net["CFBundleShortVersionString"] as? String, transport == "1.4.11",
              net["CFBundleVersion"] as? String == "1",
              net["CFBundleSupportedPlatforms"] as? [String] == ["iPhoneOS"],
              FileManager.default.isReadableFile(atPath: framework.appendingPathComponent("RayneoNet").path)
        else { throw Failure.wrongTransport }

        let modes = info["UIBackgroundModes"] as? [String] ?? []
        let protocols = info["UISupportedExternalAccessoryProtocols"] as? [String] ?? []
        let bluetooth = info["NSBluetoothAlwaysUsageDescription"] as? String ?? ""
        guard !bluetooth.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              modes.contains("bluetooth-central"), modes.contains("external-accessory"), protocols.contains(originalID)
        else { throw Failure.missingCapability }
        return Self(bundleID: id, version: version, build: build, minimumOS: minimum,
                    rayneoNet: transport, bluetoothCentral: true, externalAccessory: true)
    }
}

#if os(macOS)
@main
private enum InspectHost609 {
    static func main() {
        do {
            guard CommandLine.arguments.count == 2 else { throw Host609.Failure.wrongHost }
            let host = try Host609.inspectOriginal(URL(fileURLWithPath: CommandLine.arguments[1]))
            FileHandle.standardOutput.write(try JSONEncoder().encode(host))
        } catch {
            FileHandle.standardError.write(Data("609 bundle validation failed\n".utf8))
            exit(2)
        }
    }
}
#endif
