// swift-tools-version: 6.2
import PackageDescription

/// The platforms are the app's own floor, exactly: higher, and no target could
/// link this; lower, and every API added since would be refused at the one call
/// site that reached for it. macOS and visionOS are named at the same
/// generation so that `swift test`, on the macOS host, refuses the same APIs
/// the iOS build does.
///
/// The library has no dependencies, deliberately: *Architecture* in `AGENTS.md`
/// has the measurement. Only the test target links swift-numerics, by the URL
/// and version swift-algorithms already resolves for the app and
/// `OpenHikesData`, so the three pin one checkout.
let package = Package(
    name: "OpenHikesShared",
    platforms: [
        .iOS("18.4"),
        .macOS("15.4"),
        .visionOS("2.4"),
        .watchOS(.v11)
    ],
    products: [
        .library(name: "OpenHikesShared", targets: ["OpenHikesShared"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-numerics.git", from: "1.1.1")
    ],
    targets: [
        .target(name: "OpenHikesShared", swiftSettings: .shared),
        .testTarget(
            name: "OpenHikesSharedTests",
            dependencies: [
                "OpenHikesShared",
                .product(name: "RealModule", package: "swift-numerics")
            ],
            swiftSettings: .shared
        )
    ]
)

extension [SwiftSetting] {
    /// Two features the Xcode targets set and the Swift 6 language mode does
    /// not imply. The others in `SWIFT_APPROACHABLE_CONCURRENCY` that it does
    /// imply warn if named again.
    ///
    /// The package's `async` code relies on `NonisolatedNonsendingByDefault`,
    /// which runs a `nonisolated` `async` function on its caller's actor and
    /// not on the global executor: an intent's `perform()` runs as the same
    /// code would in the app, and a step of the watch's recorder, such as
    /// `WatchStoppedWalk.settle`, on the recorder's actor.
    ///
    /// Deliberately *not* `defaultIsolation(MainActor.self)`, which the app
    /// does set: the widget reads this package off the main actor
    /// (`TrailBasemap` projection, `SharedStore` decoding), and it does not
    /// compile.
    static var shared: Self {
        [
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault")
        ]
    }
}
