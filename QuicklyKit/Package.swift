// swift-tools-version: 6.0
import PackageDescription

// Everything in Quickly that can be tested without UI: matching, the app
// index, frecency, the calculator, and the Claude Code client.
let package = Package(
    name: "QuicklyKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "QuicklyKit", targets: ["QuicklyKit"]),
    ],
    targets: [
        .target(name: "QuicklyKit"),
        .testTarget(name: "QuicklyKitTests", dependencies: ["QuicklyKit"]),
    ]
)
