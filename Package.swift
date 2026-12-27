// swift-tools-version:5.7
// Lets the non-UI logic be tested on any machine: `swift test`
import PackageDescription
let package = Package(
    name: "NawmiCore",
    targets: [
        .target(name: "NawmiCore"),
        .testTarget(name: "NawmiCoreTests", dependencies: ["NawmiCore"]),
    ]
)
