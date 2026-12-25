//
//  OpenHikesModel+CommunityTransport.swift
//  OpenHikes
//
//  The community list's backend, which a launch builds once: the public
//  database and the curated routes behind one guard, the seeded stand-in a
//  UI scenario names, or nothing.
//

import Foundation

extension OpenHikesModel {
    /// The community list's backend: CloudKit and the curated routes, or `nil`
    /// under test, UI automation included. The public database has no sandbox,
    /// so a submission made from a test is a real one in a reviewer's queue.
    /// `nil` takes the list, the share button and the review queue away.
    ///
    /// The one way past is ``SeededCommunityTransport``, which a scenario
    /// names, with ``SeededCuratedTrailSource`` for the curated rows.
    ///
    /// `retryDeadline` is the launch's one Overpass deadline, so a `429` the
    /// curated search earns stops the place search and the trail graph too.
    /// See ``OverpassRetryDeadline``.
    static func makeCommunityTransport(retryDeadline: OverpassRetryDeadline) -> CommunityTransport? {
        #if DEBUG
        // Asked for by name, and the only way past the guard below.
        if let scenario = SeededCommunityTransport.Scenario(
            argument: AppLaunchEnvironment.launch.communityScenarioName
        ) {
            let seeded = SeededCommunityTransport(scenario: scenario)
            guard scenario.servesCuratedTrails else {
                return CommunityTransport(reading: seeded, publishing: seeded)
            }
            // Photographs for the scenario that asks for them and no other:
            // see ``SeededCommunityTransport/Scenario/commons``.
            let commons: any CommonsPhotoSourcing = scenario == .commons
                ? SeededCommonsPhotoSource()
                : DormantCommonsPhotoSource()
            let merged = MergedCommunityTransport(
                published: seeded,
                curated: SeededCuratedTrailSource(
                    showcase: scenario == .showcase,
                    answersOnce: scenario == .curatedThenUnreachable
                ),
                // Heights that reach no network, so that automation can see a
                // curated hike's chart.
                elevation: SeededElevationSource(),
                commons: commons
            )
            return CommunityTransport(reading: merged, publishing: seeded)
        }
        #endif
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        let cloudKit = CloudKitCommunityTransport()
        let merged = MergedCommunityTransport(
            published: cloudKit,
            // The one place a curated search is given the squares. Every other
            // ``CuratedTrailSource`` is built without them, so no suite can
            // reach the server through one.
            curated: CuratedTrailSource(
                cells: TrailCellLibrary(
                    server: SquareArchiveServer.live(
                        .trails,
                        requestTimeout: TrailCellLibrary.requestTimeout,
                        resourceTimeout: TrailCellLibrary.resourceTimeout
                    ),
                    downloads: OfflineCountryArchives.shared
                ),
                retryDeadline: retryDeadline
            ),
            // Every other path keeps the dormant default: see
            // ``MergedCommunityTransport/elevation``.
            elevation: ElevationSquareLibrary.live,
            commons: makeLiveCommonsSource()
        )
        return CommunityTransport(reading: merged, publishing: cloudKit)
    }
}
