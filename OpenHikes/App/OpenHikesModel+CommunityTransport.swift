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
    /// The community list's backend: the public database, the curated routes,
    /// or neither.
    ///
    /// The two sources are behind **one** guard rather than two, and that is
    /// deliberate. Overpass is the safer of the pair — it is a read against a
    /// public API, where CloudKit is a write into a database every user of this
    /// app can see — but the repository's rule is that a suite reaches no
    /// network at all, and a volunteer-run service is the last one to make an
    /// exception for. A launch that is running tests gets `nil`, exactly as it
    /// did before this feature existed, and the picker stays absent.
    ///
    /// `isRunningTests` rather than `isHostingTests`, which is the stricter of
    /// the two and is the right one here: UI automation keeps its Live
    /// Activity because an activity is part of what it tests, but nothing a UI
    /// test does should put a record in a real shared database that every
    /// other user of this app can then see. There is no sandbox for the public
    /// database the way `StoreKitTest` is meant to be one for purchases — a
    /// submission made from a test is a submission.
    ///
    /// A `nil` transport is not a stub: ``CommunityBrowser`` and the share
    /// button are simply absent for that launch, the same shape
    /// ``makeLiveActivityController(defaults:)`` is absent rather than stubbed
    /// for a hosted suite.
    ///
    /// Which left the feature with no coverage at all — the picker, the list,
    /// the preview and the share flow are all downstream of this returning
    /// something, so a green UI suite said nothing about any of them. The
    /// answer is not to loosen the guard but to add a third thing it can
    /// return: ``SeededCommunityTransport``, a debug-only stand-in a scenario
    /// selects by name. Nothing reaches it by default, and no shipping build
    /// contains it.
    ///
    /// It remains the one way past the guard, and it now covers both halves:
    /// a scenario that wants curated rows gets them from a stand-in rather
    /// than from Overpass. See ``SeededCuratedTrailSource``.
    ///
    /// `retryDeadline` is the launch's one Overpass deadline, so a `429` the
    /// curated search earns stops the place search and the trail graph too,
    /// and theirs stops it. See ``OverpassRetryDeadline``.
    static func makeCommunityTransport(retryDeadline: OverpassRetryDeadline) -> (any CommunityTransporting)? {
        #if DEBUG
        // Asked for by name, and the only way past the guard below. A launch
        // that does not name a scenario is unaffected by this branch, which is
        // what keeps the rule intact rather than merely mostly intact: the
        // exception is one a scenario has to spell out, not one it can fall
        // into. See ``SeededCommunityTransport`` for what it serves and why a
        // stub was worth building rather than leaving the feature uncovered.
        if let scenario = SeededCommunityTransport.Scenario(
            argument: AppLaunchEnvironment.communityScenarioName
        ) {
            let seeded = SeededCommunityTransport(scenario: scenario)
            guard scenario.servesCuratedTrails else { return seeded }
            // Photographs for the scenario that asks for them and no other —
            // see ``SeededCommunityTransport/Scenario/commons`` for why
            // `curated` is not it.
            let commons: any CommonsPhotoSourcing = scenario == .commons
                ? SeededCommonsPhotoSource()
                : DormantCommonsPhotoSource()
            return MergedCommunityTransport(
                published: seeded,
                curated: SeededCuratedTrailSource(
                    showcase: scenario == .showcase,
                    answersOnce: scenario == .curatedThenUnreachable
                ),
                // Heights that reached no network either, so the chart a
                // curated hike now draws is reachable from automation.
                elevation: SeededElevationSource(),
                commons: commons
            )
        }
        #endif
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return MergedCommunityTransport(
            published: CloudKitCommunityTransport(),
            // The one launch whose curated search reads the pre-built squares
            // off the tile server before it asks Overpass, and out of the
            // downloaded areas before either. Every other source is built
            // without them — see ``CuratedTrailSource`` — so no suite can
            // reach the server through one.
            curated: CuratedTrailSource(
                cells: TrailCellLibrary(
                    database: SquareArchiveServer.live(
                        .trails,
                        requestTimeout: TrailCellLibrary.requestTimeout,
                        resourceTimeout: TrailCellLibrary.resourceTimeout
                    ),
                    downloads: OfflineCountryArchives.shared
                ),
                retryDeadline: retryDeadline
            ),
            // The one launch that reads the elevation squares off the tile
            // server. Every other path here keeps the dormant default — see
            // ``MergedCommunityTransport/elevation``.
            elevation: ElevationSquareLibrary.live,
            // The one launch that asks Wikimedia, for the same reason.
            commons: makeLiveCommonsSource()
        )
    }
}
