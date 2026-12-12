// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "PermuseCore", platforms: [.macOS(.v13), .iOS(.v17)], products: [.library(name: "PermuseCore", targets: ["PermuseCore"])], targets: [.target(name: "PermuseCore", path: "Permuse/Core"), .testTarget(name: "PermuseCoreTests", dependencies: ["PermuseCore"], path: "Tests/Core")])
