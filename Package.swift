// swift-tools-version:5.9
import PackageDescription

var targets: [Target] = [
    .target(name: "SlopcordCore"),
    .testTarget(name: "SlopcordCoreTests", dependencies: ["SlopcordCore"]),
]
// The app itself needs macOS; the core builds anywhere, so it can be tested anywhere.
#if os(macOS)
targets.append(.executableTarget(name: "Slopcord", dependencies: ["SlopcordCore"]))
#endif

let package = Package(name: "Slopcord", platforms: [.macOS("26.0")], targets: targets)
