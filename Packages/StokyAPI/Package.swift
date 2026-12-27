// swift-tools-version: 6.4
import PackageDescription

// The wire layer and nothing else: how a Stoky server is spoken to.
//
// Deliberately free of UIKit/SwiftUI so it builds and tests on Linux, where
// the Stoky backend's own CI runs. Every type here mirrors a Zod schema in
// `stoky/src/lib/validations/` or what a resolver returns; the file header of
// each source says which one.
let package = Package(
    name: "StokyAPI",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "StokyAPI", targets: ["StokyAPI"]),
    ],
    targets: [
        .target(name: "StokyAPI"),
        .testTarget(name: "StokyAPITests", dependencies: ["StokyAPI"]),
    ]
)
