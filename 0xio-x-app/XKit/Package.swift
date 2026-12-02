// swift-tools-version: 6.0
import Foundation
import PackageDescription

let testsPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Tests").path
let tests: [Target] = FileManager.default.fileExists(atPath: testsPath)
    ? [.testTarget(name: "XKitTests", dependencies: ["XKit"])]
    : []

let package = Package(
    name: "XKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "XKit", targets: ["XKit"]),
    ],
    targets: [.target(name: "XKit")] + tests
)
