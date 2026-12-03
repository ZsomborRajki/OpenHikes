//
//  AppLaunchEnvironmentTests+HikingRoutes.swift
//  OpenHikesTests
//
//  `--ui-test-hiking-routes`, apart from the suite's other seams for length.
//  One App Store frame shows the hiking-routes layer, drawn from the tile
//  server's squares as a shipping launch draws it — see
//  ``HikingRouteSquares/forThisLaunch()``.
//

@testable import OpenHikes
import Testing

extension AppLaunchEnvironmentTests {
    /// The tile server's argument does not bring the layer, so the other
    /// frames' maps stay clear of every route but their own walk.
    @Test("the hiking routes are for automation only when asked for by name")
    func hikingRoutesAreOptIn() {
        func asks(_ argument: String?, isUITesting: Bool = true) -> Bool {
            AppLaunchEnvironment.asksHikingRoutes(
                askedFor: ["OpenHikes", argument].compactMap(\.self),
                isUITesting: isUITesting
            )
        }

        #expect(asks("--ui-test-hiking-routes"))
        #expect(!asks(nil))
        #expect(!asks("--ui-test-tile-server"))
        #expect(!asks("--ui-test-hiking-routes", isUITesting: false))
    }
}
