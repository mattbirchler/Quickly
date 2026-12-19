// swift-tools-version: 6.0
import PackageDescription

// Everything in Quickly that can be tested without UI: matching, the app
// index, frecency, the calculator, and the Claude Code client.
let package = Package(
    name: "QuicklyKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "QuicklyKit", targets: ["QuicklyKit"]),
        .executable(name: "quickly-eval", targets: ["quickly-eval"]),
    ],
    targets: [
        .target(name: "QuicklyKit"),
        // Measures a router model against a set of requests with known answers.
        .executableTarget(name: "quickly-eval", dependencies: ["QuicklyKit"]),
        .testTarget(name: "QuicklyKitTests", dependencies: ["QuicklyKit"]),
    ]
)
