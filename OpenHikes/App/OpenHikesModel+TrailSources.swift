//
//  OpenHikesModel+TrailSources.swift
//  OpenHikes
//
//  Where a launch's trails and places come from: the trail graphs and the
//  place search, each of which asks OpenStreetMap's pre-built squares on the
//  tile server before Overpass, and none of which a suite may reach.
//

import Foundation

extension OpenHikesModel {
    /// The launch's two trail graphs.
    ///
    /// The recorder, a hike's breakdowns and the route's colours read trails
    /// alone, and the trail maker routes over the roads that join them too.
    /// Both read the same archive on the tile server first, and Overpass
    /// where it cannot answer, which give both: the readers that want trails
    /// alone keep the edges that are trails. They keep their regions apart,
    /// ``trails`` in a directory of its own and ``routing`` in the one every
    /// earlier build kept the maker's in, because builds before this one
    /// filled the first from the public database's squares, which held the
    /// trails alone. See ``RoutingGraphArchive``.
    struct TrailGraphProviders {
        let trails: OverpassTrailGraphProvider
        let routing: OverpassTrailGraphProvider
    }

    /// The recorder's trail graph and the maker's, reading one library of
    /// squares.
    ///
    /// Two providers, and still one address to Overpass, so a `429` either
    /// earns stops both, and the searches too: they share the launch's
    /// deadline (``OverpassRetryDeadline``).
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

    /// Where the maker's *Search this area* asks, or `nil` for a launch that
    /// must not ask anything.
    ///
    /// Guarded on ``AppLaunchEnvironment/isRunningTests`` exactly as
    /// ``makeCommunityTransport(retryDeadline:)`` is, and for the harder half of the same
    /// reason: this one reaches a **volunteer-run** public API that hands out
    /// a handful of slots per address, so a suite that fell into it would be
    /// spending a real hiker's quota to assert on a stub's worth of rows.
    ///
    /// The `nil` is not a stub and is not a failure either: it withdraws the
    /// pill, the same shape ``TrailDraftController/canSnapToPaths`` takes for
    /// a launch with no trail graph. A control that cannot answer is worse
    /// than no control.
    ///
    /// The one way past the guard is ``SeededTrailPointSource``, which a
    /// scenario has to ask for by name — the exception
    /// ``makeCommunityTransport(retryDeadline:)`` makes, and on the same terms.
    ///
    /// - Parameters:
    ///   - squares: the maker's places' squares, from
    ///     ``makeMakerPlaceSquares()``, which the stop's ground reads too.
    ///   - retryDeadline: the launch's one, so a `429` the Community search or
    ///     the trail graph earned keeps this from asking too.
    static func makeTrailPointSource(
        squares: PlaceSquareLibrary?,
        retryDeadline: OverpassRetryDeadline
    ) -> (any TrailPointSourcing)? {
        #if DEBUG
        if let scenario = SeededTrailPointSource.Scenario(argument: AppLaunchEnvironment.trailPointScenarioName) {
            return SeededTrailPointSource(scenario: scenario)
        }
        #endif
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return TrailPointSource(squares: squares, retryDeadline: retryDeadline)
    }

    /// The places' squares on the tile server (see ``PlaceSquareGrid``) for
    /// the maker's place search and its stops' ground alike, or `nil` for a
    /// launch in which neither may reach the tile server.
    ///
    /// Read out of the downloaded areas first (``DownloadedPlaceSquares``),
    /// so a place search over ground the hiker downloaded asks neither the
    /// tile server nor Overpass, and answers with no signal.
    ///
    /// One library, so the maker reads the server's manifest once, and a
    /// stop's name and *Search this area* never answer from two builds of the
    /// places archive while it moves, as ``makeTrailGraphProviders(retryDeadline:)`` keeps
    /// one for the trail graph. Built whenever either reader asks: the place
    /// search reads it only outside tests, and the ground also for the App
    /// Store frames (``AppLaunchEnvironment/asksLiveMakerServices``), so this
    /// takes the ground's guard, the wider of the two.
    static func makeMakerPlaceSquares() -> PlaceSquareLibrary? {
        let isStubbed = AppLaunchEnvironment.isRunningTests
            && !AppLaunchEnvironment.asksLiveMakerServices
        guard !isStubbed else { return nil }
        let server = SquareArchiveServer.live(
            .places,
            requestTimeout: TrailCellLibrary.requestTimeout,
            resourceTimeout: TrailCellLibrary.resourceTimeout
        )
        return PlaceSquareLibrary(database: server, downloads: OfflineCountryArchives.shared)
    }

    /// What the app's own squares say about a stop in the maker: the place
    /// beside it, the path under it and its height.
    ///
    /// `nil` under tests, UI tests included, for the reason every source
    /// here is: no suite reaches the tile server, and a row's text has to be
    /// a fact about the code. The App Store frames are the exception the
    /// heights already make. See ``TrailStopGround`` for why none of this
    /// asks Overpass.
    ///
    /// - Parameter places: the maker's places' squares, from
    ///   ``makeMakerPlaceSquares()``, which the place search reads too.
    static func makeTrailStopGround(
        graph: (any TrailGraphProviding)?,
        places: PlaceSquareLibrary?
    ) -> (any TrailStopGroundReading)? {
        let isStubbed = AppLaunchEnvironment.isRunningTests
            && !AppLaunchEnvironment.asksLiveMakerServices
        guard !isStubbed, let places else { return nil }
        return TrailStopGround(
            places: places,
            graph: graph,
            elevation: makeTrailElevationSource()
        )
    }
}
