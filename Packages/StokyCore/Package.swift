// swift-tools-version: 6.4
import PackageDescription

// What the app must agree on with the web, ported function by function from
// `stoky/src/lib/`: unit conversion, stock state, the product rating and the
// offline write queue, with the files that queue is kept in. No UI. It builds
// and tests on Linux so the port can be checked against the web's own test
// vectors in the same CI.
let package = Package(
    name: "StokyCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "StokyCore", targets: ["StokyCore"]),
    ],
    dependencies: [
        .package(path: "../StokyAPI"),
    ],
    targets: [
        .target(name: "StokyCore", dependencies: [.product(name: "StokyAPI", package: "StokyAPI")]),
        .testTarget(name: "StokyCoreTests", dependencies: ["StokyCore"]),
    ]
)
