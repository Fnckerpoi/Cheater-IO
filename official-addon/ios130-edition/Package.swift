// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TurboAssistant",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "TurboAssistant", targets: ["TurboAssistant"])],
    targets: [.target(name: "TurboAssistant"), .testTarget(name: "TurboAssistantTests", dependencies: ["TurboAssistant"])]
)
