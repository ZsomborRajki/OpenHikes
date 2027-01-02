//
//  OpenHikesModel+TrailSources.swift
//  OpenHikes
//
//  Where a launch's trails and places come from: the trail graphs and the
//  place search, each of which asks the pre-built squares on the tile server
//  before Overpass, and none of which a suite may reach.
//

import Foundation

extension OpenHikesModel {
    /// The launch's two trail graphs, the recorder's and the maker's. They
    /// read the same archive and keep their regions apart, because builds
    /// v1.5-1 to v1.7-1 filled ``trails``' directory from squares that held
    /// the trails alone, and the maker needs the roads. See
    /// ``RoutingGraphArchive``.
    struct TrailGraphProviders {
        let trails: OverpassTrailGraphProvider
        let routing: OverpassTrailGraphProvider
    }

    /// The recorder's trail graph and the maker's. Overpass sees one address
    /// behind both, so they share the launch's deadline, and a `429` either
    /// earns stops both and the searches too.
    static func makeTrailGraphProviders(retryDeadline: OverpassRetryDeadline) -> TrailGraphProviders {
        // One library, so a region both ask for is one request.
        let squares = TrailGraphSquareLibrary.forThisLaunch()
        return TrailGraphProviders(
            trails: OverpassTrailGraphProvider(
                directory: OverpassTrailGraphProvider.trailsDirectory(),
                squares: squares,
                retryDeadline: retryDeadline
            ),
            routing: OverpassTrailGraphProvider(
                squares: squares,
                retryDeadline: retryDeadline
            )
        )
    }

    /// Has `providers` let go of the regions they hold in memory whenever the
    /// system is short of it, for as long as the answer is kept.
    static func releaseOnMemoryWarning(
        _ providers: [(any TrailGraphProviding)?],
        on center: NotificationCenter
    ) -> LifecycleObservation {
        LifecycleObservation(.didReceiveMemoryWarning, on: center) {
            Task {
                for provider in providers { await provider?.releaseMemory() }
            }
        }
    }

    /// Where the maker's *Search this area* asks, or `nil` under test, where
    /// no suite may spend the slots a volunteer-run API gives an address. A
    /// scenario can ask for ``SeededTrailPointSource`` by name. `nil`
    /// withdraws the pill.
    ///
    /// - Parameters:
    ///   - squares: the maker's places' squares, from
    ///     ``makeMakerPlaceSquares()``.
    ///   - retryDeadline: the launch's one, so a `429` earned elsewhere keeps
    ///     this from asking too.
    static func makeTrailPointSource(
        squares: PlaceSquareLibrary?,
        retryDeadline: OverpassRetryDeadline
    ) -> (any TrailPointSourcing)? {
        #if DEBUG
        if let scenario = SeededTrailPointSource.Scenario(
            argument: AppLaunchEnvironment.launch.trailPointScenarioName
        ) {
            return SeededTrailPointSource(scenario: scenario)
        }
        #endif
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return TrailPointSource(squares: squares, retryDeadline: retryDeadline)
    }

    /// The places' squares, downloaded areas first (``DownloadedSquares``), or
    /// `nil` for a launch that may not reach the tile server.
    ///
    /// One library for the maker's place search and its stops' ground, so that
    /// the two never answer from two builds of the archive while it moves. It
    /// takes the ground's guard, the wider of the two.
    static func makeMakerPlaceSquares() -> PlaceSquareLibrary? {
        guard !AppLaunchEnvironment.stubsMakerServices else { return nil }
        let server = SquareArchiveServer.live(
            .places,
            requestTimeout: TrailCellLibrary.requestTimeout,
            resourceTimeout: TrailCellLibrary.resourceTimeout
        )
        return PlaceSquareLibrary(server: server, downloads: OfflineCountryArchives.shared)
    }

    /// What the app's own squares say about a stop in the maker: the place
    /// beside it, the path under it and its height. `nil` under test, except
    /// for the App Store frames. See ``TrailStopGround`` for why none of this
    /// asks Overpass.
    static func makeTrailStopGround(
        graph: (any TrailGraphProviding)?,
        places: PlaceSquareLibrary?
    ) -> (any TrailStopGroundReading)? {
        guard !AppLaunchEnvironment.stubsMakerServices, let places else { return nil }
        return TrailStopGround(
            places: places,
            graph: graph,
            elevation: makeTrailElevationSource()
        )
    }
}
