//
//  TrailCellLibrary.swift
//  OpenHikes
//
//  A curated search answered from the pre-built squares: those a downloaded
//  area brought (``DownloadedSquares``), then those kept from earlier searches,
//  then the rest from the tile server.
//
//  **A part is never passed off as the whole.** ``CuratedTrailSource`` asks
//  this first and Overpass where this has no whole answer, so having none is
//  one of the things this says, in ``TrailCellAnswer``. An answer is whole only
//  when every square the area needs was read or is known not to exist, in a set
//  that is the whole world. An empty page is then a claim: no waymarked day
//  hikes there.
//
//  A square already on this device came out of such a set, so it answers for
//  its own ground whatever the server lists now. That is what lets a search
//  over downloaded ground answer with no signal, in part where it reaches past
//  the download.
//
//  Every square that arrives is kept, also when the search as a whole fails, so
//  a slow connection asks for fewer each try.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared
import os

/// What the pre-built squares had to say about an area.
nonisolated enum TrailCellAnswer: Equatable, Sendable {
    /// A page chosen from the squares that could be read, while at least one
    /// other the area needs could not be: it may be missing routes that stand
    /// nearer.
    case partial([CuratedTrail])
    /// The waymarked day hikes with a way in the area that stand nearest the
    /// point asked about, nearest first, each with its line. Fewer than were
    /// asked for is all there are.
    case trails([CuratedTrail])
    /// The squares do not reach this area: the server lists none this build
    /// reads and this device holds none of it, or it needs too many.
    case uncovered
    /// No square the area needs could be read.
    case unreachable
}

/// The pre-built squares, read through a disk cache.
nonisolated struct TrailCellLibrary: Sendable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailCells")

    /// The most squares one search may need and still be answered from them.
    ///
    /// The widest search (``CuratedTrailQuery/maximumRadiusMeters``) needs up
    /// to 117 at 47°N, 162 at 60°N, 225 at 70°N and 477 just short of 81°N,
    /// past Svalbard's northernmost islands, wherever the map stands on the
    /// grid. Nearer a pole the count runs away.
    ///
    /// Most squares in the far north are empty, and each is still a request,
    /// answered `204`: 378 of them took 1.1 to 1.5 seconds with `curl`, eight
    /// at a time, over home broadband on 2026-11-30. Nothing has been measured
    /// over a cellular connection.
    static let maximumCellsPerSearch = 480

    /// The most squares one request names. Requests go out one after another,
    /// so a superseded search is heard of between them, and one that runs out
    /// of time loses only the squares still out. The widest search is four
    /// requests at 47°N. Around Stuttgart, the busiest ground measured, 117
    /// squares were 12 MB of files.
    static let maximumCellsPerRequest = 35

    /// How long one square's request may go quiet, and how long a whole request
    /// may take, in seconds. Short, because Overpass is waiting behind a
    /// failure here, and behind a place search's (``PlaceSquareLibrary``).
    /// ``HikingRouteSquares`` has no fallback and sets its own.
    static let requestTimeout: TimeInterval = 15
    static let resourceTimeout: TimeInterval = 30

    /// One widest search (``maximumCellsPerSearch``) and more: with fewer, a
    /// search would push out squares it had just kept.
    ///
    /// Hungary's median square is 5 KB and its largest 168 KB, and a third more
    /// as a file here. On the densest ground measured, around Stuttgart, 500
    /// files would be about 50 MB.
    static let maximumFiles = 500

    static func defaultDirectory() -> URL? {
        OverpassCache.folder("TrailCells")
    }

    private let reader: SquareReader<TrailCellFile>

    /// - Parameter downloads: The squares downloaded areas hold. `nil` for a
    ///   launch with none to read, every suite's unless it passes some.
    /// - Parameter directory: Where fetched squares are kept between launches.
    ///   A suite must pass one of its own: the default is the app's `Caches`.
    init(
        server: any TrailCellFetching,
        downloads: (any DownloadedSquares)? = nil,
        directory: URL? = Self.defaultDirectory(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        let empty = TrailCellFile(relations: [])
        reader = SquareReader(
            set: .trails,
            server: server,
            downloads: downloads,
            store: directory.map { OverpassFileStore(directory: $0, maximumFiles: Self.maximumFiles, clock: clock) },
            maximumPerRequest: Self.maximumCellsPerRequest,
            empty: (file: empty, bytes: empty.encoded()),
            logger: Self.logger
        ) { _, bytes in try TrailCellFile(decoding: bytes) }
    }

    /// The `limit` day hikes the squares hold in `boxes` that stand nearest
    /// `center`, or why they cannot say. Throws only a cancellation: read as an
    /// unreachable square, it would send a request to Overpass for a search
    /// nobody is waiting for.
    @concurrent
    func trails(
        in boxes: [GridBox],
        nearest center: CLLocationCoordinate2D,
        limit: Int
    ) async throws -> TrailCellAnswer {
        guard let reading = try await reading(reaching: boxes) else { return .uncovered }
        // Every route in the area is measured, and only the page is drawn: see
        // ``CuratedTrailDecoding/trails(nearestOf:limit:)``.
        guard !reading.cells.isEmpty else {
            Self.logger.notice("No trail square could be read, so the squares give no answer.")
            return .unreachable
        }
        let candidates = reading.cells.flatMap { cell in
            CuratedTrailDecoding.candidates(in: cell, touching: boxes, from: center)
        }
        let trails = CuratedTrailDecoding.trails(nearestOf: candidates, limit: limit)
        // Counts only: which squares were read is where the hiker is looking.
        Self.logger.notice(
            """
            A search read \(reading.cells.count, privacy: .public) of \(reading.needed, privacy: .public) \
            trail squares, \(reading.downloaded, privacy: .public) of them downloaded and \
            \(reading.asked, privacy: .public) asked for, found \
            \(candidates.count, privacy: .public) routes and offers \
            \(trails.count, privacy: .public).
            """
        )
        return reading.isWhole ? .trails(trails) : .partial(trails)
    }
}

// MARK: - A typed name

/// What the squares hold by a name typed in the map's search field.
nonisolated struct TrailCellNameAnswer: Equatable, Sendable {
    /// The routes by that name, best match first, each with its line.
    var trails: [CuratedTrail]
    /// Whether a square the area needs could not be read, so that asking the
    /// same text again may find more: see
    /// ``CommunityTitleSearch/search(matching:)``. `false` where the squares do not
    /// reach the area at all, which asking again would not change.
    var isMissingSquares: Bool
}

nonisolated extension TrailCellLibrary {
    /// The day hikes the squares hold in the circle `area` draws whose name
    /// answers `query`, best match first by ``HikeNameMatch``'s rule and
    /// nearest the middle among equals: no more than `limit`, each with its
    /// line.
    ///
    /// In the circle, not its box, whose corners stand forty percent further
    /// out. Whatever squares could be read answer, because a list of routes
    /// called something claims nothing about the ones that are missing;
    /// ``TrailCellNameAnswer/isMissingSquares`` says there may be more. Nothing
    /// here asks Overpass.
    ///
    /// Only the routes whose name matches are measured and drawn, because
    /// drawing is the expensive half. Throws only a cancellation.
    @concurrent
    func trails(
        named query: String,
        around area: CommunitySearchArea,
        limit: Int
    ) async throws -> TrailCellNameAnswer {
        let locale = Locale.current
        let queryKey = HikeNameMatch.key(query.trimmingCharacters(in: .whitespacesAndNewlines), locale: locale)
        let boxes = CuratedTrailQuery.searchBoxes(for: area)
        guard !queryKey.isEmpty, limit > 0, !boxes.isEmpty else {
            return TrailCellNameAnswer(trails: [], isMissingSquares: false)
        }
        guard let reading = try await reading(reaching: boxes) else {
            return TrailCellNameAnswer(trails: [], isMissingSquares: false)
        }
        let candidates = reading.cells.flatMap { cell in
            Self.candidates(in: cell, named: queryKey, locale: locale, touching: boxes, from: area.coordinate)
                .filter { Self.reaches($0.candidate, into: area) }
        }
        let ordered = candidates.sorted { lhs, rhs in
            guard lhs.rank == rhs.rank else { return lhs.rank < rhs.rank }
            return lhs.candidate.distanceMeters < rhs.candidate.distanceMeters
        }
        let trails = CuratedTrailDecoding.drawn(ordered.lazy.map(\.candidate), limit: limit)
        // Counts only, and never the name typed.
        Self.logger.notice(
            """
            A name search read \(reading.cells.count, privacy: .public) of \(reading.needed, privacy: .public) \
            trail squares, \(reading.downloaded, privacy: .public) of them downloaded and \
            \(reading.asked, privacy: .public) asked for, found \
            \(candidates.count, privacy: .public) routes by that name and offers \
            \(trails.count, privacy: .public).
            """
        )
        return TrailCellNameAnswer(trails: trails, isMissingSquares: !reading.isWhole)
    }

    /// The relations of `cell` in the area whose name answers `queryKey`, each
    /// measured from `center` and ranked.
    private static func candidates(
        in cell: TrailCellFile,
        named queryKey: String,
        locale: Locale,
        touching boxes: [GridBox],
        from center: CLLocationCoordinate2D
    ) -> [(rank: Int, candidate: CuratedTrailDecoding.CellCandidate)] {
        var ranks: [Int64: Int] = [:]
        for relation in cell.relations {
            guard let name = relation.tags["name"],
                  let rank = HikeNameMatch.rank(nameKey: HikeNameMatch.key(name, locale: locale), queryKey: queryKey)
            else { continue }
            ranks[relation.id] = rank
        }
        guard !ranks.isEmpty else { return [] }
        let named = TrailCellFile(
            relations: cell.relations.filter { ranks[$0.id] != nil },
            coordinateScale: cell.coordinateScale
        )
        return CuratedTrailDecoding.candidates(in: named, touching: boxes, from: center).compactMap { candidate in
            ranks[candidate.relation.id].map { (rank: $0, candidate: candidate) }
        }
    }

    /// Whether a point of `candidate` stands inside the circle `area` draws.
    /// Its extent settles most routes before any point is read. A step that
    /// crosses the circle between two points outside it is not looked for: the
    /// circle is 25 km and more across, and a way's points stand meters apart.
    private static func reaches(
        _ candidate: CuratedTrailDecoding.CellCandidate,
        into area: CommunitySearchArea
    ) -> Bool {
        let center = area.coordinate
        let bounds = candidate.bounds
        // A turn either way as well, for a box across the date line from the
        // circle's middle.
        let nearestOfBox = [center.longitude, center.longitude - 360, center.longitude + 360]
            .map { longitude in
                RouteGeometry.distanceMeters(
                    from: center,
                    to: CLLocationCoordinate2D(
                        latitude: center.latitude.clamped(to: bounds.minlat...bounds.maxlat),
                        longitude: longitude.clamped(to: bounds.minlon...bounds.maxlon)
                    )
                )
            }
            .min() ?? .infinity
        guard nearestOfBox <= area.radiusMeters else { return false }
        let scale = candidate.scale
        return candidate.relation.ways.contains { way in
            way.points.contains { point in
                RouteGeometry.distanceMeters(
                    from: center,
                    to: CLLocationCoordinate2D(
                        latitude: Double(point.latitude) / scale,
                        longitude: Double(point.longitude) / scale
                    )
                ) <= area.radiusMeters
            }
        }
    }
}

// MARK: - One route

nonisolated extension TrailCellLibrary {
    /// How far apart two readings of one box's middle can be: Overpass writes a
    /// seventh decimal place that a square rounds away.
    private static let sameMiddleMeters: Double = 1

    /// The route `relationID`, whose box has its middle at `coordinate`, out of
    /// the squares this device already holds, asking for nothing. `nil` says
    /// only that they have no line for it, or only another revision of it.
    @concurrent
    func heldTrail(_ relationID: Int64, at coordinate: CLLocationCoordinate2D) async -> CuratedTrail? {
        let point = GridBox(
            south: coordinate.latitude,
            west: coordinate.longitude,
            north: coordinate.latitude,
            east: coordinate.longitude
        )
        let own = TrailCellGrid.cell(containingLatitude: coordinate.latitude, longitude: coordinate.longitude)
        // The squares around it too, because a middle on an edge can be rounded
        // to the other side. One at a time: a busy square is slow to decode.
        let names = chain(CollectionOfOne(own), TrailCellGrid.cells(reaching: point))
            .uniqued()
            .map(TrailCellGrid.recordName(for:))
        for name in names {
            // A copy with its middle elsewhere is not the one the row was drawn
            // from: Overpass answered with a newer, or the squares are of two
            // builds.
            guard let cell = reader.held([name]).files[name],
                  let trail = CuratedTrailDecoding.trail(relationID, in: cell),
                  RouteGeometry.distanceMeters(from: trail.coordinate, to: coordinate) < Self.sameMiddleMeters
            else { continue }
            return trail
        }
        return nil
    }
}

// MARK: - Reading the squares an area needs

nonisolated private extension TrailCellLibrary {
    /// The squares within reach of a search, as far as they could be read.
    struct Reading {
        var cells: [TrailCellFile]
        var needed: Int
        var downloaded: Int
        var asked: Int

        var isWhole: Bool { cells.count == needed }
    }

    /// The squares within reach of `boxes`, or `nil` when they do not reach the
    /// area: see ``TrailCellAnswer/uncovered``.
    func reading(reaching boxes: [GridBox]) async throws -> Reading? {
        let names = Self.recordNames(reaching: boxes)
        guard !names.isEmpty, names.count <= Self.maximumCellsPerSearch else { return nil }

        let reading = try await reader.read(names)
        if reading.shortfall == .uncovered {
            // A server that lists no squares says nothing of the ones already
            // here.
            guard !reading.files.isEmpty else {
                Self.logger.notice("The server lists no trail squares this build reads, so they give no answer.")
                return nil
            }
            Self.logger.notice("The server lists no trail squares this build reads; offering the ones held here.")
        }
        return Reading(
            cells: names.compactMap { reading.files[$0] },
            needed: names.count,
            downloaded: reading.downloaded,
            asked: reading.asked
        )
    }

    /// The names of every square within reach of `boxes`, each once, in the
    /// order the boxes first reach them.
    static func recordNames(reaching boxes: [GridBox]) -> [String] {
        boxes.lazy
            .flatMap(TrailCellGrid.cells(reaching:))
            .uniqued()
            .map(TrailCellGrid.recordName(for:))
    }
}
