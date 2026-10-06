// swift-tools-version: 6.0
import PackageDescription

// The wire layer and nothing else: how a Stoky server is spoken to.
//
// Deliberately free of UIKit/SwiftUI so it builds and tests on Linux, where
// the Stoky backend's own CI runs. Every type here mirrors a Zod schema in
// `stoky/src/lib/validations/` or a Prisma model; the file header of each
// source says which one.
let package = Package(
    name: "StokyAPI",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "StokyAPI", targets: ["StokyAPI"]),
    ],
    targets: [
        .target(
            name: "StokyAPI",
            swiftSettings: [.enableUpcomingFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "StokyAPITests",
            dependencies: ["StokyAPI"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
