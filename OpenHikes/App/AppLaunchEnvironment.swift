//
//  AppLaunchEnvironment.swift
//  OpenHikes
//
//  How this process was launched, for app-scoped startup work to branch on,
//  and every argument UI automation can pass it.
//

import CoreLocation
import Foundation

nonisolated enum AppLaunchEnvironment {
    /// What a launch's `--ui-test-…` arguments ask for, one property to each.
    /// They are read afresh at every access, so none belongs on a path that
    /// runs once a frame, a tile or a fix.
    struct Configuration: Sendable {
        /// Empty unless `--ui-testing` is among them, and in a release build
        /// always, so that no property below can answer for any other launch.
        private let arguments: [String]
        private let isHostingTests: Bool
        let isUITesting: Bool

        /// - Parameter isHostingTests: Not in `arguments`, because it is an
        ///   environment variable. Passed in, so that a suite can read a
        ///   hosted launch without being one.
        init(arguments: [String], isHostingTests: Bool = false) {
            self.isHostingTests = isHostingTests
            #if DEBUG
            isUITesting = arguments.contains("--ui-testing")
            self.arguments = isUITesting ? arguments : []
            #else
            isUITesting = false
            self.arguments = []
            #endif
        }

        private func has(_ argument: String) -> Bool {
            arguments.contains(argument)
        }

        /// What follows `prefix` in the first argument that has it. A name
        /// that could lead out of the bundle or the container is refused.
        private func name(after prefix: String) -> String? {
            guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
            let name = String(argument.dropFirst(prefix.count))
            return name.isEmpty || name.contains("/") || name.contains("\\") ? nil : name
        }

        /// The count after `prefix`, held to `0...limit`. `nil` only where the
        /// argument is absent, and 0 where it is no number, so that a typo
        /// never opens the device's own photo library.
        private func count(after prefix: String, limit: Int) -> Int? {
            guard arguments.contains(where: { $0.hasPrefix(prefix) }) else { return nil }
            let count = name(after: prefix).flatMap { Int($0) } ?? 0
            return min(max(0, count), limit)
        }

        // MARK: - The launch itself

        /// Whether the real Core Location stack runs, and not
        /// ``DormantLocationSource``. Never while hosting a suite: the app
        /// reaches `.onAppear` before any test does, and would put an
        /// authorization alert in front of the run.
        var usesLiveLocation: Bool {
            !isHostingTests && (!isUITesting || has("--ui-test-enable-location"))
        }

        /// Whether the sheet starts at its middle detent, not the compact one.
        var startsWithExpandedSheet: Bool { has("--ui-test-expanded-sheet") }

        /// Where the map starts, `<latitude>,<longitude>`, in place of the
        /// hiker's first fix: see ``MapView/Coordinator/launchMapStart``. A
        /// simulated fix needs the location permission, which a launch cannot
        /// set and whatever ran before it on the simulator left behind.
        ///
        /// Refused rather than clamped where it is no place on the globe.
        var mapStart: CLLocationCoordinate2D? {
            guard let parts = name(after: "--ui-test-map-start=")?
                .split(separator: ",", omittingEmptySubsequences: false),
                parts.count == 2,
                let latitude = Double(parts[0]),
                let longitude = Double(parts[1]),
                (-90...90).contains(latitude),
                (-180...180).contains(longitude) else { return nil }
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }

        /// One hue, 0…1 around ``RouteTint``'s wheel, for every route color
        /// this launch would draw at random, so that a set of pictures of one
        /// hike, each importing it afresh, shows it in one color. Refused
        /// rather than wrapped where it is off the wheel.
        var routeHue: Double? {
            name(after: "--ui-test-route-hue=")
                .flatMap { Double($0) }
                .flatMap { hue in (0...1).contains(hue) ? hue : nil }
        }

        /// Whether the first-run tips are shown, from an empty store: see
        /// ``TipLaunch``. Any other UI-testing launch has no TipKit at all, so
        /// a tip is never in the way of a suite about something else.
        var showsTips: Bool { has("--ui-test-tips") }

        /// Whether Settings finds OpenHikes Pro bought, which a UI test cannot
        /// do.
        var isSubscribedToPro: Bool { has("--ui-test-pro-subscription") }

        /// Whether each return from the background is made by the Home
        /// Screen's *Record a Hike*. A test that pressed the icon would have
        /// SpringBoard launch the app without `--ui-testing`, over the real
        /// store, if the system had ended it meanwhile. See
        /// ``HomeScreenSceneDelegate``.
        var returnsByQuickAction: Bool { has("--ui-test-quick-action") }

        /// How many seconds at one place make a stop for Auto-Pause, up to a
        /// minute, or `nil` for the minutes ``AutoPausePolicy`` ships, which no
        /// scenario can stand still for. The stop cannot be scripted into the
        /// past either: a simulated location is stamped as it is delivered.
        var autoPauseStopSeconds: Int? {
            count(after: "--ui-test-auto-pause-seconds=", limit: 60)
                .flatMap { seconds in seconds > 0 ? seconds : nil }
        }

        // MARK: - What is in the library

        /// The bundled GPX to import.
        var importedGPXFixtureName: String? { name(after: "--ui-test-import-gpx=") }

        /// The photographs to put on the imported hike: see
        /// ``SeededPhotoFixture``. At most enough to fill the strip and force
        /// it to scroll, and few enough that a scenario does not spend its
        /// budget encoding.
        var seededPhotos: SeededPhotoRequest {
            let limit = 24
            return SeededPhotoRequest(
                count: count(after: "--ui-test-seed-photos=", limit: limit) ?? 0,
                omitsFiles: has("--ui-test-omit-photo-files"),
                lastFile: name(after: "--ui-test-last-photo-file=")
                    .flatMap { SeededPhotoRequest.File(rawValue: $0) },
                placeCount: count(after: "--ui-test-seed-place-photos=", limit: limit) ?? 0
            )
        }

        /// The walks to put on the imported hike: see ``SeededWalkFixture``.
        var seededWalkFixtureName: String? { name(after: "--ui-test-seed-walks=") }

        /// How many bare hikes to put in the library: see
        /// ``SeededLibraryFixture``. At most enough to drag one row past
        /// several others and still see both ends of the list.
        var seededLibraryHikeCount: Int { count(after: "--ui-test-seed-hikes=", limit: 12) ?? 0 }

        /// Whether to put three trails in the library that start near one
        /// another: see ``SeededLibraryFixture/seedNearbyTrails(in:)``.
        var seedsNearbyTrails: Bool { has("--ui-test-seed-nearby-trails") }

        /// The bundled GPX whose opening stretch is a recording under way: see
        /// ``SeededRecordingFixture``.
        var seededRecordingFixtureName: String? { name(after: "--ui-test-seed-recording=") }

        /// Whether that recording cannot be read by this launch: see
        /// ``SeededRecordingFixture/makeUnreadable(in:)``.
        var leavesRecordingUnreadable: Bool { has("--ui-test-unreadable-recording") }

        // MARK: - Stand-ins for a server

        // A launch under test that names none of these has no such source at
        // all: see *Rules that hold it up* in `AGENTS.md`.

        /// The public database: see ``SeededCommunityTransport``.
        var communityScenarioName: String? { name(after: "--ui-test-community=") }

        /// The links' records in it: see ``SeededHikeLinkTransport``.
        var hikeLinkScenarioName: String? { name(after: "--ui-test-hike-link=") }

        /// OpenStreetMap's places: see ``SeededTrailPointSource``.
        var trailPointScenarioName: String? { name(after: "--ui-test-trail-points=") }

        /// The list of areas to download: see ``SeededOfflineCountryServer``.
        var offlineCountriesScenarioName: String? { name(after: "--ui-test-offline-countries=") }

        /// The bundled trail graph a recording is matched against and the maker
        /// routes over: see ``BundledTrailGraphProvider``.
        var trailGraphFixtureName: String? { name(after: "--ui-test-trail-graph=") }

        /// Whether a hike opened for the first time finds seeded Commons
        /// photographs: see ``OpenHikesModel/makeHikeCommonsPhotoSource()``.
        var seedsHikeCommonsPhotos: Bool { has("--ui-test-hike-commons") }

        // MARK: - Stand-ins for the system's own

        /// Whether the weather is a fixed reading, where WeatherKit needs an
        /// entitlement, a token and the network.
        var stubsWeather: Bool { has("--ui-test-weather") }

        /// How many photographs the stand-in photo library holds, at most
        /// enough to fill the review grid and force it to scroll. 0 is an
        /// empty library, and `nil` the device's own, behind a system alert:
        /// see ``PhotoLibrarySource``.
        var stubbedLibraryPhotoCount: Int? { count(after: "--ui-test-photo-library=", limit: 24) }

        /// How many of those the hiker has shared with the app, until *Select
        /// More Photos* shares the rest. `nil` is access to all of them.
        var sharedLibraryPhotoCount: Int? { count(after: "--ui-test-shared-library-photos=", limit: 24) }

        // MARK: - Refused saves

        // No sequence of taps makes the store or the disk refuse, and a test
        // has to reach what the app says when one does.

        /// The save that ends a recording, once: see
        /// ``OpenHikesModel/uiTestingSave()``.
        var failsFirstSave: Bool { has("--ui-test-fail-first-save") }

        /// The maker's photo copies, for *Try Again* and *Skip*.
        var refusesTrailPhotoCopy: Bool { has("--ui-test-refuse-trail-photo-copy") }

        /// *Reset* on a hike whose listing is gone.
        var refusesPublicationReset: Bool { has("--ui-test-refuse-publication-reset") }

        /// *Delete* on a hike.
        var refusesHikeDeletion: Bool { has("--ui-test-refuse-hike-deletion") }

        /// *Delete* in the photo gallery: see ``PhotoViewerDeletion``.
        var refusesPhotoDeletion: Bool { has("--ui-test-refuse-photo-deletion") }

        // MARK: - Real services

        // For the App Store frames alone, which shoot whatever comes back. A
        // test that asserted on it would be about Apple's map data, or decided
        // by the tile server's builds and uptime.

        /// Whether the trail maker asks Apple Maps for directions and the tile
        /// server for heights and places. Never Overpass: no launch under
        /// automation may ask a volunteer-run server.
        var asksLiveMakerServices: Bool { has("--ui-test-live-maker") }

        /// Whether the map may ask the tile server, where every other launch
        /// under test has the raster tiles of openstreetmap.org alone: see
        /// ``VectorTileArchives/forThisLaunch()``.
        var asksTileServer: Bool { has("--ui-test-tile-server") }

        /// Whether the hiking-routes layer may ask it for its squares: see
        /// ``HikingRouteSquares/forThisLaunch()``. Apart from the argument
        /// above, so that the other frames' maps stay clear of every route but
        /// the walk each is about.
        var asksHikingRoutes: Bool { has("--ui-test-hiking-routes") }
    }

    /// This launch's own.
    static let launch = Configuration(
        arguments: ProcessInfo.processInfo.arguments,
        isHostingTests: isHostingTests
    )

    private static let uiTestingDefaultsSuite = "tappium.com.OpenHikes.UITesting"

    /// Whether this process was launched to host a test bundle.
    ///
    /// Both test bundles are hosted by the app, so it launches — and runs its
    /// `init`s and `.task`s — before a single test does. Startup work that
    /// writes shared state (a widget payload in the App Group, a recovered
    /// recording journal) therefore lands underneath suites whose whole
    /// subject is that state. It's a race no test can win, so the writers
    /// stay behind this flag.
    static let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// UI tests run in a separate runner, so the app process does not carry
    /// `XCTestConfigurationFilePath`; the launch argument is its explicit flag.
    static let isUITesting = launch.isUITesting

    static let isRunningTests = isHostingTests || isUITesting

    /// See ``Configuration/usesLiveLocation``.
    static let usesLiveLocation = launch.usesLiveLocation

    /// Whether the maker's requests to Apple Maps and the tile server are
    /// stubbed or left out: see ``Configuration/asksLiveMakerServices``.
    static let stubsMakerServices = isRunningTests && !launch.asksLiveMakerServices

    /// Gives UI automation fresh settings without erasing the normal
    /// simulator app's preferences.
    static func makeDefaults() -> UserDefaults {
        guard isUITesting else { return .standard }
        guard let defaults = UserDefaults(
            suiteName: uiTestingDefaultsSuite
        ) else {
            preconditionFailure("Could not create UI-testing defaults.")
        }
        defaults.removePersistentDomain(forName: uiTestingDefaultsSuite)
        return defaults
    }

    /// A per-launch, empty directory for the tips' store, for a launch that
    /// asked for them.
    ///
    /// Per launch rather than per simulator, so every scenario starts from a
    /// first launch whatever the one before it closed, and the simulator app's
    /// own tips — kept in TipKit's default store — are never what a scenario
    /// reads or writes.
    static func tipDatastoreDirectory() -> URL? {
        guard isUITesting else { return nil }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "OpenHikesTips-\(ProcessInfo.processInfo.processIdentifier)",
                isDirectory: true
            )
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }

    /// Recording UI tests use the real Core Location source but keep their
    /// crash-recovery journal out of the app's durable recording directory.
    static func recordingJournalDirectory() -> URL? {
        guard isUITesting else { return nil }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "OpenHikesUITesting-\(ProcessInfo.processInfo.processIdentifier)",
                isDirectory: true
            )
    }
}
