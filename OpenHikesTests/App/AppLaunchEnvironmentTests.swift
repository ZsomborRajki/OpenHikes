//
//  AppLaunchEnvironmentTests.swift
//  OpenHikesTests
//

import CoreLocation
@testable import OpenHikes
import Testing

@Suite("App launch environment")
struct AppLaunchEnvironmentTests {
    @Test("normal launches keep live location and ignore test-only options")
    func normalLaunch() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: [
                "OpenHikes",
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=ThumseeLoopFast",
            ]
        )

        #expect(!configuration.isUITesting)
        #expect(!configuration.startsWithExpandedSheet)
        #expect(configuration.usesLiveLocation)
        #expect(configuration.importedGPXFixtureName == nil)
    }

    @Test("UI-test launches opt into deterministic surfaces")
    func uiTestLaunch() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: [
                "OpenHikes",
                "--ui-testing",
                "--ui-test-expanded-sheet",
                "--ui-test-enable-location",
                "--ui-test-import-gpx=ThumseeLoopFast",
            ]
        )

        #expect(configuration.isUITesting)
        #expect(configuration.startsWithExpandedSheet)
        #expect(configuration.usesLiveLocation)
        #expect(
            configuration.importedGPXFixtureName
                == "ThumseeLoopFast"
        )
    }

    /// The stand-in public database, and the two halves of the guarantee that
    /// adding one had to preserve.
    ///
    /// A scenario that names one gets it; a launch that does not name one gets
    /// nothing, whatever else it passed. The second half is the one worth a
    /// test: the rule has always been that no suite reaches the real shared
    /// database, and the only thing standing between a hosted suite and a
    /// submission somebody else can read is that this stays `nil`.
    @Test("a stand-in community database is only ever selected by name")
    func communityScenarioIsExplicit() {
        let named = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-community=seeded"]
        )
        #expect(named.communityScenarioName == "seeded")
        #expect(SeededCommunityTransport.Scenario(argument: named.communityScenarioName) == .seeded)

        let silent = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-expanded-sheet"]
        )
        #expect(silent.communityScenarioName == nil)
        #expect(SeededCommunityTransport.Scenario(argument: silent.communityScenarioName) == nil)

        // A shipping launch cannot ask at all: the argument is only read for a
        // `--ui-testing` process, and a release build is never one.
        let shipping = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-test-community=seeded"]
        )
        #expect(shipping.communityScenarioName == nil)
    }

    /// The stand-in place search, on the same terms as the database above:
    /// named, or absent.
    @Test("a stand-in place search is only ever selected by name")
    func trailPointScenarioIsExplicit() {
        let named = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-trail-points=refused"]
        )
        #expect(SeededTrailPointSource.Scenario(argument: named.trailPointScenarioName) == .refused)

        let silent = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes", "--ui-testing"])
        #expect(silent.trailPointScenarioName == nil)

        let shipping = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-test-trail-points=seeded"]
        )
        #expect(shipping.trailPointScenarioName == nil)
    }

    /// A name nobody defined is not a database.
    @Test("an unknown community scenario selects nothing")
    func unknownCommunityScenarioIsRefused() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-community=whatever"]
        )
        #expect(configuration.communityScenarioName == "whatever")
        #expect(SeededCommunityTransport.Scenario(argument: configuration.communityScenarioName) == nil)
    }

    @Test("UI-test location stays off unless explicitly requested")
    func uiTestLocationDefaultsOff() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing"]
        )

        #expect(!configuration.usesLiveLocation)
    }

    /// The launch that hosts this suite is the subject: both unit bundles run
    /// inside the app, which reaches `.onAppear` — and `locationManager.start()`
    /// with it — before the first test does.
    @Test("app-hosted test launches keep Core Location dormant")
    func hostedTestLaunchHasNoLiveLocation() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes"],
            isHostingTests: true
        )

        #expect(!configuration.isUITesting)
        #expect(!configuration.usesLiveLocation)
    }

    /// The UI-test flag says "this launch wants the live feed"; hosting a test
    /// bundle says "this launch must not have it". A hosted launch cannot
    /// legitimately carry both, but the refusal is worth pinning: the flag is
    /// the only way `usesLiveLocation` was ever true under `--ui-testing`, and
    /// an ordering that let it win here would put an authorization alert in
    /// front of a suite.
    @Test("the live-location argument does not override a hosted launch")
    func hostedTestLaunchIgnoresLiveLocationArgument() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-enable-location"],
            isHostingTests: true
        )

        #expect(!configuration.usesLiveLocation)
    }

    /// Reads the real process and not a parsed argument list, because a
    /// configuration can be right about its arguments and never be told that
    /// it is hosted, which starts the real manager underneath every unit run.
    @Test("this very launch is hosted, and therefore uses no live location")
    func thisLaunchUsesNoLiveLocation() {
        #expect(AppLaunchEnvironment.isHostingTests)
        #expect(AppLaunchEnvironment.isRunningTests)
        #expect(!AppLaunchEnvironment.usesLiveLocation)
    }

    /// One value holds the half that reads and the half that writes, so `nil`
    /// is neither.
    @Test("this very launch is hosted, and therefore has no community backend")
    func thisLaunchHasNoCommunityTransport() {
        #expect(OpenHikesModel.makeCommunityTransport(retryDeadline: OverpassRetryDeadline()) == nil)
    }

    /// The four factories behind it are the maker's routers, heights, places
    /// and ground.
    @Test("this very launch is hosted, and therefore asks no live service for the maker")
    func thisLaunchStubsTheMakersServices() {
        #expect(AppLaunchEnvironment.stubsMakerServices)
    }

    @Test("fixture and scenario names cannot escape the app bundle", arguments: ["../private", "..\\private"])
    func fixtureNameRejectsPaths(name: String) {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: [
                "OpenHikes",
                "--ui-testing",
                "--ui-test-import-gpx=\(name)",
                "--ui-test-offline-countries=\(name)",
            ]
        )

        #expect(configuration.importedGPXFixtureName == nil)
        #expect(configuration.offlineCountriesScenarioName == nil)
    }

    @Test("seeded counts are read and clamped")
    func seededCounts() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: [
                "OpenHikes",
                "--ui-testing",
                "--ui-test-seed-photos=8",
                "--ui-test-omit-photo-files",
                "--ui-test-seed-hikes=999",
                "--ui-test-seed-nearby-trails",
                "--ui-test-seed-walks=HalfLoop",
            ]
        )

        #expect(configuration.seededPhotos.count == 8)
        #expect(configuration.seededPhotos.omitsFiles)
        #expect(configuration.seedsNearbyTrails)
        #expect(configuration.seededWalkFixtureName == "HalfLoop")
        // Clamped rather than honoured: a scenario asking for a thousand
        // hikes is a typo, and seeding them would be all the scenario did.
        #expect(configuration.seededLibraryHikeCount == 12)
    }

    /// Absent and zero are different answers here, which is the whole reason
    /// this one is optional while the seeded counts are not: a scenario has to
    /// be able to ask for a library with nothing in it, and that is not the
    /// same as asking for the real one.
    @Test("an absent photo library argument is not an empty library")
    func stubbedLibraryDistinguishesAbsentFromEmpty() {
        let absent = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing"]
        )
        let empty = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-photo-library=0"]
        )
        let filled = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-photo-library=4"]
        )
        let absurd = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-photo-library=999"]
        )
        let unreadable = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-photo-library=some"]
        )
        let unrequested = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-test-photo-library=4"]
        )

        #expect(absent.stubbedLibraryPhotoCount == nil)
        #expect(empty.stubbedLibraryPhotoCount == 0)
        #expect(filled.stubbedLibraryPhotoCount == 4)
        #expect(absurd.stubbedLibraryPhotoCount == 24)
        // Never `nil`, which would open the real library.
        #expect(unreadable.stubbedLibraryPhotoCount == 0)
        // Without `--ui-testing` the stub is not reachable at all, so a stray
        // argument on a shipping launch still reads the hiker's own library.
        #expect(unrequested.stubbedLibraryPhotoCount == nil)
    }

    /// A stop of no seconds, or of none that can be read, is the shipping one.
    @Test("a shorter Auto-Pause stop is bounded")
    func autoPauseStopSeconds() {
        func seconds(_ value: String) -> Int? {
            AppLaunchEnvironment.Configuration(
                arguments: ["OpenHikes", "--ui-testing", "--ui-test-auto-pause-seconds=\(value)"]
            )
            .autoPauseStopSeconds
        }

        #expect(seconds("4") == 4)
        #expect(seconds("0") == nil)
        #expect(seconds("-4") == nil)
        #expect(seconds("soon") == nil)
        #expect(seconds("9000") == 60)
    }

    /// A hue is a place on the wheel, so anything that is not one is refused
    /// outright rather than wrapped: a typo asking for 68 would otherwise
    /// come out as some colour nobody chose.
    @Test("a route hue off the wheel is refused")
    func routeHueOffTheWheel() {
        for value in ["68", "-0.1", "nan", "blue", ""] {
            let configuration = AppLaunchEnvironment.Configuration(
                arguments: ["OpenHikes", "--ui-testing", "--ui-test-route-hue=\(value)"]
            )
            #expect(configuration.routeHue == nil, "\(value) is not a hue")
        }
    }

    /// Where the map starts is read as a coordinate or not at all: anything
    /// off the globe, or not two numbers, is refused rather than clamped onto
    /// it.
    @Test("a map start is read as a coordinate, and anything else is refused")
    func mapStart() {
        let named = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-map-start=47.71842,12.831774"]
        )
        #expect(named.mapStart?.latitude == 47.71842)
        #expect(named.mapStart?.longitude == 12.831774)

        for value in ["", "47.7", "47.7,12.8,3", "91,12.8", "47.7,181", "nan,12.8", "north,east", "47.7,"] {
            let configuration = AppLaunchEnvironment.Configuration(
                arguments: ["OpenHikes", "--ui-testing", "--ui-test-map-start=\(value)"]
            )
            #expect(configuration.mapStart == nil, "\(value) is not a coordinate")
        }
    }
}
