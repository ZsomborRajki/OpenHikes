//
//  TrailGraphSquareLibrary.swift
//  OpenHikes
//
//  A region of the trail graph from the pre-built archive on the tile server
//  (``RoutingGraphArchive``), which both of a launch's trail graph providers
//  ask before Overpass.
//
//  An answer is given only from an archive of the whole world, so an empty
//  graph means there are no trails there. `nil` sends the region to Overpass:
//  the server lists no archive this build reads, or the tile could not be
//  read. One that failed is left for a minute, so that a tile too large for
//  the signal is not begun again on every ask.
//
//  Nothing is shared or kept here, because ``OverpassTrailGraphProvider`` does
//  both. A request ends when its caller's task is cancelled.
//
//  A region a downloaded area holds is read off the device before the server
//  is asked (``DownloadedSquares``), and answers with no signal.
//
//  The graph is the one ``OverpassTrailGraphProvider/decodeGraph(from:)``
//  reads from Overpass for the region's box, joined at the same node ids,
//  except that a segment with no length is kept: see ``graph(of:crossing:)``.

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared
import os

/// The trail graph's pre-built squares. An actor for the tiles that failed,
/// which both of a launch's providers go by.
actor TrailGraphSquareLibrary {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailGraphSquares")

    /// How long a request may go quiet, and take in all, in seconds. A tile
    /// can be 1.7 MB (Paris) and is mostly asked for while a recording walks
    /// on.
    static let requestTimeout: TimeInterval = 30
    static let resourceTimeout: TimeInterval = 120
    /// How long a tile that could not be read is left before it is asked for
    /// again, in seconds.
    static let failedRetry: TimeInterval = HikingRouteSquares.failedRetry

    /// The trail graph for this launch, or `nil` for a launch under test: no
    /// suite reaches the tile server. One library serves both providers.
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

    /// The regions, a tile each.
    nonisolated private let reader: SquareReader<TrailGraphSquareFile>
    private let clock: @Sendable () -> Date
    /// The tiles that could not be read, and until when they are left.
    private var failedUntil: [String: Date] = [:]

    /// - Parameter downloads: The regions downloaded areas hold, an area's own
    ///   and those a few kilometres round it. `nil` where there are none to
    ///   read.
    init(
        database: any TrailCellFetching,
        downloads: (any DownloadedSquares)? = nil,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        let empty = TrailGraphSquareFile(ways: [])
        reader = SquareReader(
            set: .routing,
            database: database,
            downloads: downloads,
            empty: (file: empty, bytes: empty.encoded()),
            logger: Self.logger
        ) { _, bytes in try TrailGraphSquareFile(decoding: bytes) }
        self.clock = clock
    }

    /// The graph of `region`, out of a download or one request, or `nil` where
    /// neither can say.
    func graph(for region: TrailGraphRegion) async -> TrailGraph? {
        guard !Task.isCancelled else { return nil }
        if let downloaded = downloadedGraph(for: region) { return downloaded }
        guard let name = Self.squareName(of: region), !hasFailedRecently(name) else { return nil }
        // A request given up on did not fail, so it is not left for a minute,
        // and a large tile's graph is not built for nobody.
        guard let reading = try? await reader.fetch([name]), !Task.isCancelled else { return nil }
        if let file = reading.files[name] {
            return Self.graph(of: file, crossing: Self.bounds(of: region))
        }
        // A server that lists no archive did not fail either: the tile is
        // asked for again the next time its region is.
        guard reading.shortfall != .uncovered else { return nil }
        let now = clock()
        failedUntil = failedUntil.filter { $0.value > now }
        failedUntil[name] = now.addingTimeInterval(Self.failedRetry)
        return nil
    }

    /// Whether the tile named `name` could not be read less than
    /// ``failedRetry`` ago.
    private func hasFailedRecently(_ name: String) -> Bool {
        failedUntil[name].map { $0 > clock() } ?? false
    }
}

// MARK: - What a download holds

extension TrailGraphSquareLibrary {
    /// Whether a download holds `region` that came onto this device after the
    /// one a kept copy of it was read over. The provider then reads the region
    /// again out of the download. Synchronous, and reads the archives'
    /// directories alone, because it is asked for every kept region.
    ///
    /// - Parameter arrival: The ``downloadArrival(of:)`` read just before the
    ///   copy was asked for, `nil` where no download held the region then.
    ///   Never the moment the copy landed: a request out as an area opens
    ///   lands after the area's arrival, and would keep a copy that never read
    ///   the download. A download going supersedes nothing.
    nonisolated func downloadSupersedes(_ region: TrailGraphRegion, readOver arrival: Date?) -> Bool {
        guard let current = downloadArrival(of: region) else { return false }
        return arrival.map { current > $0 } ?? true
    }

    /// When a download that holds `region` came onto this device, or `nil`
    /// where none does.
    nonisolated func downloadArrival(of region: TrailGraphRegion) -> Date? {
        guard let downloads = reader.downloads, let name = Self.squareName(of: region) else { return nil }
        return downloads.trailGraphSquareArrival(named: name)
    }

    /// The graph of `region` where a download holds it, asking nothing of the
    /// server; `nil` where none does, or its bytes are not a file this build
    /// reads.
    func downloadedGraph(for region: TrailGraphRegion) -> TrailGraph? {
        guard let name = Self.squareName(of: region),
              let square = reader.held([name]).files[name]
        else { return nil }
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

    /// The box of a region, which is the box the provider asks Overpass about.
    static func bounds(of region: TrailGraphRegion) -> Bounds {
        Bounds(
            south: SlippyTileMath.lat(y: region.y + 1, z: region.zoom),
            west: SlippyTileMath.lon(x: region.x, z: region.zoom),
            north: SlippyTileMath.lat(y: region.y, z: region.zoom),
            east: SlippyTileMath.lon(x: region.x + 1, z: region.zoom)
        )
    }

    /// The graph of every way of `square` that crosses `bounds`, whole: an
    /// edge for each segment between two nodes, numbered by its place in the
    /// way.
    ///
    /// A segment with no length is kept, which the Overpass decoder leaves
    /// out. A square holds positions to a millionth of a degree, so two nodes
    /// a few centimetres apart can be one point here, and leaving the segment
    /// out would cut the trail in two: 330 of 75 million segments, in two
    /// samples of the planet.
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
    /// not only by a node inside. The step is read the short way round, as the
    /// tool files a way by it
    /// (``TrailGraphSquareGrid/turn(fromLongitude:to:)``): one from 179.9° to
    /// −179.9° crosses the regions at both edges of the map, and none at
    /// Greenwich.
    static func crosses(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D, _ bounds: Bounds) -> Bool {
        let deltaY = end.latitude - start.latitude
        let turn = TrailGraphSquareGrid.turn(fromLongitude: start.longitude, to: end.longitude)
        guard turn != 0 else {
            return clips(from: start, deltaX: end.longitude - start.longitude, deltaY: deltaY, bounds)
        }
        // Read the short way, the step runs on past ±180° from either end: a
        // region on its start's side meets it running on from the start, and
        // one on its end's side running back from the end.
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
