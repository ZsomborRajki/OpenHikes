//
//  TrailGraphSquareLibrary.swift
//  OpenHikes
//
//  A region of the trail graph answered from the pre-built graph on the tile
//  server: the tile the region is, from one request, and the graph of every
//  way in it that crosses the region.
//
//  Both of a launch's trail graph providers ask this before they ask
//  Overpass: the recorder's, which a hike's breakdowns and the route's
//  colours read too, and the trail maker's. The archive holds every trail
//  and the roads that join them (``RoutingGraphArchive``), which is what an
//  Overpass answer for the region holds, so a region reads the same from
//  either; the readers that want trails alone keep the edges that are
//  trails (``TrailGraphEdge/isTrail``), as they always did.
//
//  An answer is the region's ways, given only when the server's archive is
//  the whole world, so an empty graph means there are no trails there. No
//  answer, `nil`, is the server listing no archive this build reads, or a
//  tile that should be readable and was not. Either sends the region to
//  Overpass exactly as it went before there were squares.
//
//  A tile is one region, and the provider shares one fetch between the
//  callers of a region and keeps what it read for thirty days
//  (``OverpassTrailGraphProvider``), so nothing is shared or kept here. A
//  request runs in its caller's task, and ends when that is cancelled.
//
//  A tile that could not be read is left for a minute, as the hiking-routes
//  layer leaves one: its region goes to Overpass meanwhile, and a tile too
//  large for the signal is not downloaded again from the start every time
//  its region is asked for.
//
//  ## A downloaded area's regions first
//
//  Where the hiker downloaded an area for the OpenHikes map, its regions are
//  on the device (``DownloadedTrailGraphSquares``), and a region is read out
//  of the download before the server is asked, so ground the hiker
//  downloaded asks nothing of the network and is answered with no signal. A
//  downloaded region is the server's own, cut out of the archive the server
//  lists, and kept for as long as the download, so it is as current as the
//  moment it is read: the provider keeps it the thirty days it keeps a
//  region fetched then.
//
//  The provider keeps the regions it read, and asks here only for one it
//  does not hold. So a region it kept from before a download arrived, from
//  the server, from Overpass or from an earlier build of the area, is no
//  longer current once a download holds it
//  (``downloadSupersedes(_:readOver:)``), and is read again out of the
//  download. And a route longer than the provider may ask the network
//  about is still given every region a download holds
//  (``downloadedGraph(for:)``), which costs no request.
//
//  A kept region is dated by the download that held it as it was asked
//  for, never by when its answer landed. A request out to the server or
//  Overpass as an area opens lands after the area's arrival, and an area's
//  arrival is stamped before its archives open, so a copy read in either
//  gap would be dated later than the download it never read, and kept as
//  current for a month.
//
//  ## The same graph as Overpass's
//
//  A region's graph is read from a square as `OverpassTrailGraphDecoding`
//  reads an Overpass answer for the region's box: every way that crosses the
//  box, whole, an edge for each segment between two different nodes, joined
//  at the nodes' ids. The one difference is a segment with no length, which
//  a square keeps and the decoder leaves out — see
//  ``graph(of:crossing:)``.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared
import os

/// The trail graph's pre-built squares.
///
/// An actor for the one thing it holds, the tiles that failed, which both of
/// a launch's providers go by.
actor TrailGraphSquareLibrary {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailGraphSquares")

    /// How long a request may go quiet, and take in all, in seconds: the
    /// hiking-routes layer's, because a tile can be as large as one of its
    /// squares (the largest, over Paris, is 1.7 MB) and is mostly asked for
    /// while a recording walks on, with Overpass behind it if it fails.
    static let requestTimeout: TimeInterval = 30
    static let resourceTimeout: TimeInterval = 120
    /// How long a tile that could not be read is left before it is asked
    /// for again, in seconds: ``HikingRouteSquares/failedRetry``, for the
    /// same reason.
    static let failedRetry: TimeInterval = HikingRouteSquares.failedRetry

    /// The trail graph for this launch, read from the tile server, or `nil`
    /// for a launch under test, UI tests included: no suite reaches the tile
    /// server (see ``SquareArchiveServer``). One library serves both of the
    /// launch's providers, which read the same tiles.
    static func forThisLaunch() -> TrailGraphSquareLibrary? {
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return TrailGraphSquareLibrary(
            database: SquareArchiveServer.live(
                .routing,
                requestTimeout: requestTimeout,
                resourceTimeout: resourceTimeout
            ),
            downloads: OfflineCountryArchives.shared
        )
    }

    /// What asking the server for one tile came to.
    private enum Read: Sendable {
        case square(TrailGraphSquareFile)
        /// The server lists no archive this build reads. Not a failure: the
        /// tile is asked for again the next time its region is.
        case uncovered
        case failed
    }

    private let database: any TrailCellFetching
    /// The regions the downloaded areas brought, read first. `nil` for a
    /// launch with none to read, every suite's unless it passes some.
    nonisolated private let downloads: (any DownloadedTrailGraphSquares)?
    private let clock: @Sendable () -> Date
    /// The tiles that could not be read, and until when they are left.
    private var failedUntil: [String: Date] = [:]

    /// - Parameter downloads: The regions downloaded areas hold, which the
    ///   launch's library reads out of ``OfflineCountryArchives/shared``.
    init(
        database: any TrailCellFetching,
        downloads: (any DownloadedTrailGraphSquares)? = nil,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.database = database
        self.downloads = downloads
        self.clock = clock
    }

    /// The trails of `region`, out of a download or one request, or `nil`
    /// where neither can say.
    func graph(for region: TrailGraphRegion) async -> TrailGraph? {
        guard !Task.isCancelled else { return nil }
        if let downloaded = downloadedGraph(for: region) { return downloaded }
        guard let name = Self.squareName(of: region), !hasFailedRecently(name) else { return nil }
        let read = await Self.read(name, from: database)
        // A request given up on did not fail, so it is not left for a minute,
        // and a large tile's graph is not built for nobody.
        guard !Task.isCancelled else { return nil }
        switch read {
        case .square(let file):
            return Self.graph(of: file, crossing: Self.bounds(of: region))

        case .uncovered:
            return nil

        case .failed:
            let now = clock()
            failedUntil = failedUntil.filter { $0.value > now }
            failedUntil[name] = now.addingTimeInterval(Self.failedRetry)
            return nil
        }
    }

    /// Whether the tile named `name` could not be read less than
    /// ``failedRetry`` ago.
    private func hasFailedRecently(_ name: String) -> Bool {
        failedUntil[name].map { $0 > clock() } ?? false
    }

    /// One tile, asked for by name with the manifest beside it. Off the
    /// actor, so one region's tile is not decoded while another waits.
    @concurrent
    private static func read(_ name: String, from database: any TrailCellFetching) async -> Read {
        let fetch: TrailCellFetch
        do {
            fetch = try await database.fetch(cellsNamed: [name])
        } catch {
            if !Task.isCancelled {
                logger.error(
                    "A trail graph square could not be reached: \(error.localizedDescription, privacy: .public)"
                )
            }
            return .failed
        }
        switch fetch.manifest {
        case .complete:
            break

        case .absent, .partial:
            return .uncovered

        case .unread:
            return .failed
        }
        switch fetch.cells[name] ?? .failed {
        case .found(let bytes):
            guard let square = try? TrailGraphSquareFile(decoding: bytes) else {
                logger.error("Square \(name, privacy: .public) is not a file this build reads.")
                return .failed
            }
            return .square(square)

        case .absent:
            // No tile, in a set that is the whole world: ground with no
            // trails on it.
            return .square(TrailGraphSquareFile(ways: []))

        case .failed:
            return .failed
        }
    }
}

// MARK: - What a download holds

extension TrailGraphSquareLibrary {
    /// Whether a download holds `region` that came onto this device after
    /// the one a kept copy of it was read over: a copy the provider kept
    /// from the server, from Overpass or from an earlier build of the area,
    /// which the download now answers for. Synchronous, for the provider to
    /// ask each time it reads a region it keeps; it reads the archives'
    /// directories alone.
    ///
    /// - Parameter arrival: The ``downloadArrival(of:)`` read just before
    ///   the copy was asked for, `nil` where no download held the region
    ///   then. Two arrivals are compared, never an arrival and a moment the
    ///   copy was read: see the file header. A download going supersedes
    ///   nothing: a copy read out of one is of the newest build that held
    ///   the region, no older than any build left.
    nonisolated func downloadSupersedes(_ region: TrailGraphRegion, readOver arrival: Date?) -> Bool {
        guard let current = downloadArrival(of: region) else { return false }
        return arrival.map { current > $0 } ?? true
    }

    /// When a download that holds `region` came onto this device, or `nil`
    /// where none does: what ``downloadSupersedes(_:readOver:)`` dates a
    /// kept copy against, and what a reader keeping answers worked out over
    /// the region compares (``OverpassTrailLegRouter``).
    nonisolated func downloadArrival(of region: TrailGraphRegion) -> Date? {
        guard let downloads, let name = Self.squareName(of: region) else { return nil }
        return downloads.trailGraphSquareArrival(named: name)
    }

    /// The ways of `region` where a download holds it, read off the device
    /// and asking nothing of the server; `nil` where no download holds it,
    /// or its bytes are not a file this build reads. What a provider
    /// assembles a route's regions past its network budget from
    /// (``TrailGraphProviding/assembledGraph(covering:)``).
    func downloadedGraph(for region: TrailGraphRegion) -> TrailGraph? {
        guard let name = Self.squareName(of: region),
              let bytes = downloads?.trailGraphSquare(named: name)
        else { return nil }
        guard let square = try? TrailGraphSquareFile(decoding: bytes) else {
            Self.logger.error("Downloaded region \(name, privacy: .public) is not a file this build reads.")
            return nil
        }
        return Self.graph(of: square, crossing: Self.bounds(of: region))
    }
}

// MARK: - Reading a region out of a square

nonisolated extension TrailGraphSquareLibrary {
    /// What the tile `region` is, is called on the server and in a download,
    /// or `nil` for one that is not a region of the graph.
    private static func squareName(of region: TrailGraphRegion) -> String? {
        TrailGraphSquareGrid.square(
            forRegionX: region.x,
            y: region.y,
            zoom: region.zoom,
            squareZoom: RoutingGraphArchive.zoom
        )
        .map(RoutingGraphArchive.squareName(for:))
    }

    /// A box in degrees.
    struct Bounds: Equatable, Sendable {
        var south: Double
        var west: Double
        var north: Double
        var east: Double
    }

    /// The box of a region of the graph — the box the provider asks Overpass
    /// about.
    static func bounds(of region: TrailGraphRegion) -> Bounds {
        Bounds(
            south: SlippyTileMath.lat(y: region.y + 1, z: region.zoom),
            west: SlippyTileMath.lon(x: region.x, z: region.zoom),
            north: SlippyTileMath.lat(y: region.y, z: region.zoom),
            east: SlippyTileMath.lon(x: region.x + 1, z: region.zoom)
        )
    }

    /// The graph of every way of `square` that crosses `bounds`, whole, read
    /// as `OverpassTrailGraphDecoding` reads an Overpass answer: an edge for
    /// each segment between two nodes, numbered by its place in the way.
    ///
    /// Except that a segment with no length is kept. A square holds positions
    /// to a millionth of a degree (``TrailGraphSquareFile/standardCoordinateScale``),
    /// so two of a way's nodes a few centimetres apart can be one point here,
    /// and leaving out the segment between them, as the decoder leaves out
    /// one with no length, would cut the trail in two at it: 330 of 75
    /// million segments, in two samples of the planet's trails. A square
    /// cannot tell those from the rarer nodes OpenStreetMap itself has on one
    /// spot, which the decoder leaves out, so it keeps those too; either way
    /// the trail stays joined where OpenStreetMap joins it.
    static func graph(of square: TrailGraphSquareFile, crossing bounds: Bounds) -> TrailGraph {
        let scale = Double(square.coordinateScale)
        var nodes: [Int64: TrailGraphNode] = [:]
        var edges: [TrailGraphEdge] = []
        for way in square.ways {
            let coordinates = way.nodes.map { node in
                CLLocationCoordinate2D(
                    latitude: Double(node.latitude) / scale,
                    longitude: Double(node.longitude) / scale
                )
            }
            guard coordinates.adjacentPairs().contains(where: { crosses(from: $0, to: $1, bounds) }) else { continue }
            for (index, ((from, fromCoordinate), (to, toCoordinate)))
                in zip(way.nodes, coordinates).adjacentPairs().enumerated() {
                guard from.id != to.id,
                      Mercator.isRepresentable(latitude: fromCoordinate.latitude, longitude: fromCoordinate.longitude),
                      Mercator.isRepresentable(latitude: toCoordinate.latitude, longitude: toCoordinate.longitude)
                else { continue }
                let length = RouteGeometry.distanceMeters(from: fromCoordinate, to: toCoordinate)
                guard length.isFinite else { continue }
                nodes[from.id] = TrailGraphNode(id: from.id, coordinate: fromCoordinate)
                nodes[to.id] = TrailGraphNode(id: to.id, coordinate: toCoordinate)
                edges.append(TrailGraphEdge(
                    id: TrailGraphEdgeID(wayID: way.id, segmentIndex: index),
                    fromNodeID: from.id,
                    toNodeID: to.id,
                    lengthMeters: length,
                    name: way.tags[.name],
                    hikingRouteName: way.tags[.hikingRoute],
                    sacScale: way.tags[.sacScale],
                    trailVisibility: way.tags[.trailVisibility],
                    access: way.tags[.access],
                    surface: way.tags[.surface],
                    tracktype: way.tags[.tracktype],
                    highway: way.highway
                ))
            }
        }
        return TrailGraph(sorting: nodes.values, edges: edges)
    }

    /// Whether the segment from `start` to `end` touches `bounds`, edges
    /// included: Overpass's box finds a way by any segment that crosses it,
    /// not only by a node inside. The plane of latitude and longitude, which
    /// is a region's own few kilometres, with the step read the short way
    /// round, as the tool files a way by it
    /// (``TrailGraphSquareGrid/turn(fromLongitude:to:)``): a step from 179.9°
    /// to −179.9° crosses the regions at both edges of the map, whose squares
    /// hold it, and none at Greenwich.
    static func crosses(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D, _ bounds: Bounds) -> Bool {
        let deltaY = end.latitude - start.latitude
        let turn = TrailGraphSquareGrid.turn(fromLongitude: start.longitude, to: end.longitude)
        guard turn != 0 else {
            return clips(from: start, deltaX: end.longitude - start.longitude, deltaY: deltaY, bounds)
        }
        // Read the short way, the step runs on past ±180° from either end,
        // and a region stands on the map once: one on its start's side meets
        // it running on from the start, and one on its end's side running
        // back from the end.
        let deltaX = end.longitude + turn - start.longitude
        return clips(from: start, deltaX: deltaX, deltaY: deltaY, bounds)
            || clips(from: end, deltaX: -deltaX, deltaY: -deltaY, bounds)
    }

    /// Whether the segment that runs `deltaX` east and `deltaY` north from
    /// `start` touches `bounds` (``SquareStepClip``).
    private static func clips(
        from start: CLLocationCoordinate2D,
        deltaX: Double,
        deltaY: Double,
        _ bounds: Bounds
    ) -> Bool {
        SquareStepClip(west: bounds.west, south: bounds.south, east: bounds.east, north: bounds.north)
            .touches(from: (x: start.longitude, y: start.latitude), step: (x: deltaX, y: deltaY))
    }
}
