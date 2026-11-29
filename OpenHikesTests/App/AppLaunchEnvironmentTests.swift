//
//  AppLaunchEnvironmentTests.swift
//  OpenHikesTests
//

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
        // `--ui-testing` process, and the parsing is not compiled into a
        // release build in the first place.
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

    /// The one assertion here that reads the real process rather than a parsed
    /// argument list, because the bug this closes was in the wiring between the
    /// two: the configuration was right about arguments and never asked about
    /// hosting, so the app host started the real manager underneath every unit
    /// run. Running at all proves `isHostingTests`; the point is what follows
    /// from it.
    @Test("this very launch is hosted, and therefore uses no live location")
    func thisLaunchUsesNoLiveLocation() {
        #expect(AppLaunchEnvironment.isHostingTests)
        #expect(AppLaunchEnvironment.isRunningTests)
        #expect(!AppLaunchEnvironment.usesLiveLocation)
    }

    @Test("fixture names cannot escape the app bundle")
    func fixtureNameRejectsPaths() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: [
                "OpenHikes",
                "--ui-testing",
                "--ui-test-import-gpx=../private",
            ]
        )

        #expect(configuration.importedGPXFixtureName == nil)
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

        #expect(configuration.seededPhotoCount == 8)
        #expect(configuration.omitsSeededPhotoFiles)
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
        let unrequested = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-test-photo-library=4"]
        )

        #expect(absent.stubbedLibraryPhotoCount == nil)
        #expect(empty.stubbedLibraryPhotoCount == 0)
        #expect(filled.stubbedLibraryPhotoCount == 4)
        #expect(absurd.stubbedLibraryPhotoCount == 24)
        // Without `--ui-testing` the stub is not reachable at all, so a stray
        // argument on a shipping launch still reads the hiker's own library.
        #expect(unrequested.stubbedLibraryPhotoCount == nil)
    }

    @Test("the failure, weather and import-selection seams are opt-in")
    func failureAndWeatherSeams() {
        let requested = AppLaunchEnvironment.Configuration(
            arguments: [
                "OpenHikes",
                "--ui-testing",
                "--ui-test-fail-first-save",
                "--ui-test-refuse-trail-photo-copy",
                "--ui-test-refuse-publication-reset",
                "--ui-test-refuse-hike-deletion",
                "--ui-test-refuse-photo-deletion",
                "--ui-test-lose-import-selection",
                "--ui-test-weather",
                "--ui-test-live-maker",
            ]
        )
        let quiet = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes", "--ui-testing"])

        #expect(requested.failsFirstSave)
        #expect(requested.refusesTrailPhotoCopy)
        #expect(requested.refusesPublicationReset)
        #expect(requested.refusesHikeDeletion)
        #expect(requested.refusesPhotoDeletion)
        #expect(requested.losesImportSelection)
        #expect(requested.stubsWeather)
        #expect(requested.asksLiveMakerServices)
        #expect(!quiet.failsFirstSave)
        #expect(!quiet.refusesTrailPhotoCopy)
        #expect(!quiet.refusesPublicationReset)
        #expect(!quiet.refusesHikeDeletion)
        #expect(!quiet.refusesPhotoDeletion)
        // An import takes the selection on every launch that did not ask for
        // the losing side of that race.
        #expect(!quiet.losesImportSelection)
        #expect(!quiet.stubsWeather)
        // The maker's routes and heights stay stubbed unless asked for: an
        // assertion about a route would otherwise be one about Apple's map.
        #expect(!quiet.asksLiveMakerServices)
    }

    @Test("a recording under way and one route colour are read by name and value")
    func seededRecordingAndRouteHue() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: [
                "OpenHikes",
                "--ui-testing",
                "--ui-test-seed-recording=KoenigsseeRinnkendlsteig",
                "--ui-test-route-hue=0.68",
            ]
        )

        #expect(configuration.seededRecordingFixtureName == "KoenigsseeRinnkendlsteig")
        #expect(configuration.routeHue == 0.68)
    }

    /// The first-run tips are something a UI scenario asks for by name, so
    /// every other one — and every App Store screenshot — runs without them.
    @Test("the first-run tips are shown to automation only when asked for")
    func tipsAreOptIn() {
        let asked = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes", "--ui-testing", "--ui-test-tips"])
        let quiet = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes", "--ui-testing"])

        #expect(asked.showsTips)
        #expect(!quiet.showsTips)
    }

    /// A scenario cannot stand still for five minutes, so it asks for a stop
    /// it can wait out. Nothing else can: a launch that is not UI testing
    /// keeps the shipping rule whatever its arguments say.
    @Test("a shorter Auto-Pause stop is for automation, and bounded")
    func autoPauseStopSeconds() {
        func seconds(_ argument: String?, isUITesting: Bool = true) -> Int? {
            AppLaunchEnvironment.autoPauseStopSeconds(
                askedFor: ["OpenHikes", argument].compactMap(\.self),
                isUITesting: isUITesting
            )
        }

        #expect(seconds("--ui-test-auto-pause-seconds=4") == 4)
        #expect(seconds(nil) == nil)
        #expect(seconds("--ui-test-auto-pause-seconds=4", isUITesting: false) == nil)
        #expect(seconds("--ui-test-auto-pause-seconds=0") == nil)
        #expect(seconds("--ui-test-auto-pause-seconds=soon") == nil)
        #expect(seconds("--ui-test-auto-pause-seconds=9000") == 60)
    }

    /// The App Store frames ask for the map a hiker gets. Nothing else can:
    /// every other test launch draws openstreetmap.org's raster tiles, so no
    /// run is decided by the tile server's builds or its uptime.
    @Test("the tile server is for automation only when asked for")
    func tileServerIsOptIn() {
        func asks(_ argument: String?, isUITesting: Bool = true) -> Bool {
            AppLaunchEnvironment.asksTileServer(
                askedFor: ["OpenHikes", argument].compactMap(\.self),
                isUITesting: isUITesting
            )
        }

        #expect(asks("--ui-test-tile-server"))
        #expect(!asks(nil))
        #expect(!asks("--ui-test-tile-server", isUITesting: false))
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
        #expect(named.mapStart == .init(latitude: 47.71842, longitude: 12.831774))

        for value in ["", "47.7", "47.7,12.8,3", "91,12.8", "47.7,181", "nan,12.8", "north,east", "47.7,"] {
            let configuration = AppLaunchEnvironment.Configuration(
                arguments: ["OpenHikes", "--ui-testing", "--ui-test-map-start=\(value)"]
            )
            #expect(configuration.mapStart == nil, "\(value) is not a coordinate")
        }
    }

    /// Every test-only option is inert without `--ui-testing`, which is what
    /// stops a stray argument on a shipping launch from seeding a hiker's
    /// library or faking their weather.
    @Test("test-only seams stay off on a normal launch")
    func seamsIgnoredWithoutUITesting() {
        let configuration = AppLaunchEnvironment.Configuration(
            arguments: [
                "OpenHikes",
                "--ui-test-seed-photos=8",
                "--ui-test-omit-photo-files",
                "--ui-test-seed-hikes=2",
                "--ui-test-seed-nearby-trails",
                "--ui-test-fail-first-save",
                "--ui-test-refuse-trail-photo-copy",
                "--ui-test-refuse-publication-reset",
                "--ui-test-refuse-hike-deletion",
                "--ui-test-refuse-photo-deletion",
                "--ui-test-lose-import-selection",
                "--ui-test-weather",
                "--ui-test-live-maker",
                "--ui-test-seed-recording=KoenigsseeRinnkendlsteig",
                "--ui-test-route-hue=0.68",
                "--ui-test-tips",
                "--ui-test-map-start=47.71842,12.831774",
            ]
        )

        #expect(configuration.seededPhotoCount == 0)
        #expect(!configuration.omitsSeededPhotoFiles)
        #expect(configuration.seededLibraryHikeCount == 0)
        #expect(!configuration.seedsNearbyTrails)
        #expect(!configuration.failsFirstSave)
        #expect(!configuration.refusesTrailPhotoCopy)
        #expect(!configuration.refusesPublicationReset)
        #expect(!configuration.refusesHikeDeletion)
        #expect(!configuration.refusesPhotoDeletion)
        #expect(!configuration.losesImportSelection)
        #expect(!configuration.stubsWeather)
        #expect(!configuration.asksLiveMakerServices)
        #expect(configuration.seededRecordingFixtureName == nil)
        #expect(configuration.routeHue == nil)
        #expect(!configuration.showsTips)
        #expect(configuration.mapStart == nil)
    }
}
