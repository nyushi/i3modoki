// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "i3modoki", platforms: [.macOS(.v13)], targets: [
    .target(name: "Core"),
    .executableTarget(name: "i3modoki", dependencies: ["Core"]),
    .testTarget(name: "CoreTests", dependencies: ["Core"])
])
