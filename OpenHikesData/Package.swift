// swift-tools-version: 6.2
import PackageDescription

/// *Architecture* in `AGENTS.md` says what this package is, and
/// `OpenHikesShared`'s manifest why the platforms are these. Built statically,
/// because a dynamic library is a dylib load on the launch path for nothing.
///
/// Only the test target links swift-numerics. swift-algorithms already resolves
/// it for the library, so naming it by the same URL adds no checkout and no
/// module to a product.
let package = Package(
    name: "OpenHikesData",
    platforms: [
        .iOS("18.4"),
        .macOS("15.4"),
        .visionOS("2.4"),
        .watchOS(.v11)
    ],
    products: [
        .library(name: "OpenHikesData", targets: ["OpenHikesData"])
    ],
    dependencies: [
        .package(path: "../OpenHikesShared"),
        .package(url: "https://github.com/apple/swift-collections/", from: "1.6.0"),
        .package(url: "https://github.com/apple/swift-algorithms/", from: "1.2.1"),
        .package(url: "https://github.com/apple/swift-numerics.git", from: "1.1.1")
    ],
    targets: [
        .target(
            name: "OpenHikesData",
            dependencies: [
                "OpenHikesShared",
                .product(name: "Algorithms", package: "swift-algorithms"),
                .product(name: "DequeModule", package: "swift-collections")
            ],
            swiftSettings: .data
        ),
        .testTarget(
            name: "OpenHikesDataTests",
            dependencies: [
                "OpenHikesData",
                .product(name: "RealModule", package: "swift-numerics")
            ],
            swiftSettings: .data
        )
    ]
)

extension [SwiftSetting] {
    /// The app target's language, so a file moved here compiles to the same
    /// thing it compiled to there: `OpenHikesShared`'s two upcoming features,
    /// the one `SWIFT_APPROACHABLE_CONCURRENCY` adds to them in Swift 6 mode
    /// (isolated conformances), and the main-actor default isolation that
    /// `OpenHikesShared` must not have.
    static var data: Self {
        [
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .defaultIsolation(MainActor.self)
        ]
    }
}
