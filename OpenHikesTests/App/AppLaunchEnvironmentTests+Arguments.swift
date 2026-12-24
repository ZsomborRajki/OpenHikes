//
//  AppLaunchEnvironmentTests+Arguments.swift
//  OpenHikesTests
//
//  Every `--ui-test-…` argument, held to the one rule they share. A new one
//  takes a row in the table.
//

import CoreLocation
@testable import OpenHikes
import Testing

extension AppLaunchEnvironmentTests {
    /// An argument, and whether a launch gives the answer it asks for.
    nonisolated struct Argument: CustomTestStringConvertible, Sendable {
        let text: String
        let isHeeded: @Sendable (AppLaunchEnvironment.Configuration) -> Bool

        var testDescription: String { text }
    }

    nonisolated static let arguments: [Argument] = [
        Argument(text: "--ui-test-auto-pause-seconds=4") { $0.autoPauseStopSeconds == 4 },
        Argument(text: "--ui-test-community=seeded") { $0.communityScenarioName == "seeded" },
        // A launch that is no test has the live feed without asking.
        Argument(text: "--ui-test-enable-location") { $0.isUITesting && $0.usesLiveLocation },
        Argument(text: "--ui-test-expanded-sheet") { $0.startsWithExpandedSheet },
        Argument(text: "--ui-test-fail-first-save") { $0.failsFirstSave },
        Argument(text: "--ui-test-hike-commons") { $0.seedsHikeCommonsPhotos },
        Argument(text: "--ui-test-hike-link=slow") { $0.hikeLinkScenarioName == "slow" },
        Argument(text: "--ui-test-hiking-routes") { $0.asksHikingRoutes },
        Argument(text: "--ui-test-import-gpx=ThumseeLoopFast") { $0.importedGPXFixtureName == "ThumseeLoopFast" },
        Argument(text: "--ui-test-last-photo-file=missing") { $0.seededPhotos.lastFile == .missing },
        Argument(text: "--ui-test-live-maker") { $0.asksLiveMakerServices },
        Argument(text: "--ui-test-map-start=45,12") { $0.mapStart?.latitude == 45 && $0.mapStart?.longitude == 12 },
        Argument(text: "--ui-test-offline-countries=refused") { $0.offlineCountriesScenarioName == "refused" },
        Argument(text: "--ui-test-omit-photo-files") { $0.seededPhotos.omitsFiles },
        Argument(text: "--ui-test-photo-library=4") { $0.stubbedLibraryPhotoCount == 4 },
        Argument(text: "--ui-test-pro-subscription") { $0.isSubscribedToPro },
        Argument(text: "--ui-test-quick-action") { $0.returnsByQuickAction },
        Argument(text: "--ui-test-refuse-hike-deletion") { $0.refusesHikeDeletion },
        Argument(text: "--ui-test-refuse-photo-deletion") { $0.refusesPhotoDeletion },
        Argument(text: "--ui-test-refuse-publication-reset") { $0.refusesPublicationReset },
        Argument(text: "--ui-test-refuse-trail-photo-copy") { $0.refusesTrailPhotoCopy },
        Argument(text: "--ui-test-route-hue=0.25") { $0.routeHue == 0.25 },
        Argument(text: "--ui-test-seed-hikes=2") { $0.seededLibraryHikeCount == 2 },
        Argument(text: "--ui-test-seed-nearby-trails") { $0.seedsNearbyTrails },
        Argument(text: "--ui-test-seed-photos=8") { $0.seededPhotos.count == 8 },
        Argument(text: "--ui-test-seed-place-photos=1") { $0.seededPhotos.placeCount == 1 },
        Argument(text: "--ui-test-seed-recording=ThumseeLoop") { $0.seededRecordingFixtureName == "ThumseeLoop" },
        Argument(text: "--ui-test-seed-walks=HalfLoop") { $0.seededWalkFixtureName == "HalfLoop" },
        Argument(text: "--ui-test-shared-library-photos=2") { $0.sharedLibraryPhotoCount == 2 },
        Argument(text: "--ui-test-tile-server") { $0.asksTileServer },
        Argument(text: "--ui-test-tips") { $0.showsTips },
        Argument(text: "--ui-test-trail-graph=ThumseeLoopTrails") { $0.trailGraphFixtureName == "ThumseeLoopTrails" },
        Argument(text: "--ui-test-trail-points=seeded") { $0.trailPointScenarioName == "seeded" },
        Argument(text: "--ui-test-unreadable-recording") { $0.leavesRecordingUnreadable },
        Argument(text: "--ui-test-weather") { $0.stubsWeather },
    ]

    nonisolated private static let everyArgument = arguments.map(\.text)

    /// The arguments heeded in a launch of `launch`, by their text.
    private static func heeded(in launch: [String]) -> [String] {
        let configuration = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes"] + launch)
        return arguments.filter { $0.isHeeded(configuration) }.map(\.text)
    }

    /// Alone, so that the tile server's does not bring the hiking routes and
    /// a scenario's does not bring another service.
    @Test("an argument counts beside --ui-testing, and answers for itself alone", arguments: arguments)
    func argumentIsHeededBesideUITesting(argument: Argument) {
        #expect(Self.heeded(in: ["--ui-testing", argument.text]) == [argument.text])
        #expect(Self.heeded(in: [argument.text, "--ui-testing"]) == [argument.text])
    }

    @Test("every argument at once is every answer")
    func everyArgumentIsHeededTogether() {
        #expect(Self.heeded(in: ["--ui-testing"] + Self.everyArgument) == Self.everyArgument)
    }

    /// Which is what stops a stray argument on a shipping launch from seeding
    /// a hiker's library or faking their weather. The values are spelled out,
    /// because a row that is not heeded could still answer something else.
    @Test(
        "nothing is asked without an argument, nor by any without --ui-testing",
        arguments: [["--ui-testing"], everyArgument]
    )
    func nothingIsAsked(launch: [String]) {
        #expect(Self.heeded(in: launch).isEmpty)

        let configuration = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes"] + launch)
        #expect(configuration.autoPauseStopSeconds == nil)
        #expect(configuration.communityScenarioName == nil)
        #expect(configuration.hikeLinkScenarioName == nil)
        #expect(configuration.importedGPXFixtureName == nil)
        #expect(configuration.mapStart == nil)
        #expect(configuration.offlineCountriesScenarioName == nil)
        #expect(configuration.routeHue == nil)
        #expect(configuration.seededLibraryHikeCount == 0)
        #expect(configuration.seededPhotos == SeededPhotoRequest())
        #expect(configuration.seededRecordingFixtureName == nil)
        #expect(configuration.seededWalkFixtureName == nil)
        #expect(configuration.sharedLibraryPhotoCount == nil)
        #expect(configuration.stubbedLibraryPhotoCount == nil)
        #expect(configuration.trailGraphFixtureName == nil)
        #expect(configuration.trailPointScenarioName == nil)
    }
}
