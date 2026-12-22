//
//  TrailCellLibrary.swift
//  OpenHikes
//
//  A curated search answered from the pre-built squares: which squares the
//  area needs, the ones this device already holds — those a downloaded area
//  brought (``DownloadedSquares``), then those kept from earlier searches
//  — a request for the rest, several for a wide search, and the day hikes in
//  them that are in the area and nearest its middle. So a search over ground
//  the hiker downloaded asks nothing of the network, and answers with no
//  signal.
//
//  ``CuratedTrailSource`` asks this first and Overpass only when this has no
//  answer. What makes that safe is that **having no answer is one of the
//  things this can say**, and it says it rather than guessing:
//
//  - ``TrailCellAnswer/trails(_:)`` is the page of what the squares hold in
//    the area: the routes nearest the point that was asked about, as many
//    as were asked for. It is chosen from all of them — an empty one means
//    there are no waymarked day hikes there — and it is only given when the
//    squares are the whole world, and every square the area needs was read
//    or is known not to exist.
//  - ``TrailCellAnswer/uncovered`` is the squares not reaching this area:
//    no archive of them the tile server lists that this build reads, and
//    none of the area's on this device. See ``TrailCellFetch/Manifest``.
//  - ``TrailCellAnswer/partial(_:)`` is the same page chosen from the
//    squares this device could read, when at least one other square the area
//    needs should be readable and was not, or the server no longer lists one
//    to read. A square this device holds came out of a set that was the
//    whole world, a download's included, so it answers for its own ground
//    whatever the server lists now.
//  - ``TrailCellAnswer/unreachable`` is no square the area needs that could
//    be read.
//
//  The two non-answers send the search to Overpass exactly as it went before
//  there were squares, so no search Overpass could answer is ever worse than
//  it was: the squares can be absent, half uploaded, or out of reach, and the
//  list still fills. A search wider than Overpass is asked about has the
//  squares alone, and without them it fails as a search does: see
//  ``CuratedTrailSource/listings(near:limit:)``.
//
//  **A part is never passed off as the whole.** Answering from four squares
//  of six as if from six would be a list that looks complete and is missing
//  a valley, with nothing on screen to say so — the failure
//  ``CuratedTrailNotice`` exists to rule out. So four squares of six are a
//  ``TrailCellAnswer/partial(_:)``, which sends the search to Overpass as a
//  non-answer does, and is drawn only when Overpass cannot be asked or does
//  not answer, with the gap said under the button. That is the search over
//  ground the hiker downloaded, with no signal, framed wide enough to reach
//  past the download: the download's day hikes are there to draw, and a
//  non-answer would have put the last search's in their place.
//
//  **What did arrive is still kept.** The four squares are no whole answer,
//  and they are four the next search does not have to fetch. A wide search asks
//  in several requests, one after another — see ``maximumCellsPerRequest`` —
//  and each one's squares are kept as it lands, so on a connection too slow
//  to carry the search in one try, each try asks only for what the one before
//  could not read.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import os

/// What the pre-built squares had to say about an area.
nonisolated enum TrailCellAnswer: Equatable, Sendable {
    /// A page of ``trails(_:)`` chosen from the squares that could be read,
    /// while at least one other square the area needs could not be: the
    /// routes of part of the area, which may be missing some that stand
    /// nearer.
    case partial([CuratedTrail])
    /// The waymarked day hikes with a way in the area that stand nearest the
    /// point asked about — as many as were asked for, nearest first, each
    /// with its line. Fewer than were asked for is all there are.
    case trails([CuratedTrail])
    /// The squares do not reach this area, and this device holds none of
    /// its own, so nothing is known about it.
    case uncovered
    /// No square the area needs could be read.
    case unreachable
}

/// The pre-built squares, read through a disk cache.
nonisolated struct TrailCellLibrary: Sendable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailCells")

    /// The most squares one search may need and still be answered from them.
    ///
    /// The widest search the app allows — see
    /// ``CuratedTrailQuery/maximumRadiusMeters`` — needs up to 117 at 47°N,
    /// 162 at 60°N, 225 at 70°N and 477 short of 81°N, past the northernmost
    /// of Svalbard's islands, where a square is under five kilometres wide.
    /// Each is the most a map can need there wherever it stands on the grid,
    /// which is what a limit has to cover: a map panned north of Longyearbyen
    /// needs 378, and one over Ny-Ålesund 387. Past this the area is close
    /// enough to a pole that the count runs away, and the squares give no
    /// answer: Overpass is asked instead where the search is one it may be
    /// asked about, and a wider one fails.
    ///
    /// The count is not the whole cost. The far north is nearly all squares
    /// with nothing on them, and on the tile server each is a request of its
    /// own, answered with a `204`, ``SquareArchiveServer/concurrentRequests``
    /// at a time, so a first search there is hundreds of round trips. As
    /// many as the map panned north of Longyearbyen needs, 378 empty squares
    /// of `trails-20261124-16` around 79°N, asked for eight at a time over
    /// one connection, took 1.1 to 1.5 seconds on 2026-11-30 over a home
    /// broadband connection. That was `curl` sending the requests this
    /// sends, not the app, and nothing has been measured over a cellular
    /// connection, where each round trip is longer. An empty square is kept
    /// like any other (``TrailCellStore``), so a search there asks for none
    /// of them again while their files are still on disk and unexpired: for
    /// thirty days at most, and less once other searches push them out of
    /// that store's ``TrailCellStore/maximumFiles``, least recently used
    /// first, or the system takes back `Caches`. What a search pays for
    /// beyond that is the squares that hold routes, a file each: see
    /// ``maximumCellsPerRequest`` for what those measured.
    static let maximumCellsPerSearch = 480

    /// The most squares one request names.
    ///
    /// The tile server answers a square at a time, a few of a request's at
    /// once (``SquareArchiveServer/concurrentRequests``), each square with
    /// ``requestTimeout`` to itself and the request with ``resourceTimeout``
    /// in all, so a slow connection that runs a request out of time loses
    /// only the squares still out: what arrived is kept. Thirty-five is what
    /// the widest search named before the ceiling was raised, at 47°N, and
    /// what a request to the public database, which gave back nothing when
    /// it failed as a whole, was cut to. A wider search is four requests at 47°N and five at 60°N, sent
    /// one after another, so a superseded search is heard of between them,
    /// and each one's squares are kept as it lands. Around Stuttgart, the
    /// busiest ground measured, 117 squares were 12 MB of files.
    static let maximumCellsPerRequest = 35

    /// How long one square's request may go quiet, and take in all, in
    /// seconds.
    ///
    /// Short, and set rather than left to the system's own (a minute of
    /// silence, and a week for the whole), because of what waits behind a
    /// failure here: ``CuratedTrailSource`` asks Overpass instead, and a
    /// hiker should reach that in seconds rather than after a spinner has
    /// outlasted their patience. A place search has Overpass behind it too,
    /// and takes these (see ``PlaceSquareLibrary``). The hiking-routes layer
    /// has nothing to fall back on, and sets its own (see
    /// ``HikingRouteSquares``).
    static let requestTimeout: TimeInterval = 15
    static let resourceTimeout: TimeInterval = 30

    /// The squares, asked for ``maximumCellsPerRequest`` at a time. A launch
    /// with nowhere to keep them fetches them for every search, and breaks
    /// nothing.
    private let reader: SquareReader<TrailCellFile>

    /// - Parameter downloads: The squares downloaded areas hold, which the
    ///   app's launch reads out of ``OfflineCountryArchives/shared``: the
    ///   squares that reach an area and a wide margin round it. `nil` for a
    ///   launch with none to read, every suite's unless it passes some.
    /// - Parameter directory: Where fetched squares are kept between
    ///   launches. A suite passes one of its own, and must: the default is
    ///   the app's `Caches`. See *Deliberate test seams* in the repository
    ///   instructions.
    init(
        database: any TrailCellFetching,
        downloads: (any DownloadedSquares)? = nil,
        directory: URL? = TrailCellStore.defaultDirectory(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        let empty = TrailCellFile(relations: [])
        reader = SquareReader(
            set: .trails,
            database: database,
            downloads: downloads,
            store: directory.map { TrailCellStore(directory: $0, clock: clock) },
            maximumPerRequest: Self.maximumCellsPerRequest,
            empty: (file: empty, bytes: empty.encoded()),
            logger: Self.logger
        ) { _, bytes in try TrailCellFile(decoding: bytes) }
    }

    /// The `limit` day hikes the squares hold in `boxes` that stand nearest
    /// `center`, those of the squares that could be read, or why they cannot
    /// say.
    ///
    /// Throws only a cancellation: a search superseded mid-fetch is not an
    /// unreachable square, and reporting it as one would send a request to
    /// Overpass on behalf of a search nobody is waiting for.
    @concurrent
    func trails(
        in boxes: [CuratedTrailQuery.BoundingBox],
        nearest center: CLLocationCoordinate2D,
        limit: Int
    ) async throws -> TrailCellAnswer {
        guard let reading = try await reading(reaching: boxes) else { return .uncovered }
        // Every route in the area is measured, and only the page is drawn:
        // see ``CuratedTrailDecoding/trails(nearestOf:limit:)``. A route two
        // squares both hold is measured twice and drawn once — see
        // ``CuratedTrailDecoding/drawn(_:limit:)``.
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
    /// Whether a square the area needs could not be read, so asking the same
    /// question again may find more: what lets the search field ask again
    /// for the same text — see ``CommunityBrowser/search(matching:)``.
    /// `false` where the squares do not reach the area at all, which asking
    /// again would not change.
    var isMissingSquares: Bool
}

nonisolated extension TrailCellLibrary {
    /// The day hikes the squares hold in the circle `area` draws whose name
    /// answers `query`: those whose name starts with it ahead of those whose
    /// name only holds it, by ``HikeNameMatch``'s rule, and nearest the
    /// circle's middle among equals. No more than `limit` of them, each with
    /// its line.
    ///
    /// What the map's search field finds of OpenStreetMap's routes around the
    /// map: see ``CuratedTrailSourcing/trails(matching:near:limit:)``.
    ///
    /// **In the circle, not its box.** The squares are found from the box
    /// around the circle, and a route is offered only once a point of it is
    /// inside the circle: the box's corners stand forty percent further out
    /// than its radius, and a route out there spent a place on the page that
    /// a route inside the circle was owed.
    ///
    /// **Whatever squares could be read answer, and a part is not said to be
    /// one.** An empty page from ``trails(in:nearest:limit:)`` is a claim —
    /// *no waymarked day hikes here* — which is why a part of its answer is
    /// told apart from the whole. A list of the routes called something claims
    /// nothing about the routes that are not, and sits in the search results
    /// beside the hiker's own hikes and Apple's places, so the matches of the
    /// squares that could be read are offered as they are, and none is
    /// offered where none could be. What is said is that a square was missed,
    /// so the same text can ask again (``TrailCellNameAnswer/isMissingSquares``).
    /// Nothing here asks Overpass, which would be asked again at every pause
    /// in the typing.
    ///
    /// **Only the routes whose name matches are measured and drawn.** The name
    /// is one tag, and drawing a route — copying its ways out and joining
    /// them — is the expensive half of reading a square: see
    /// ``CuratedTrailDecoding/trails(nearestOf:limit:)``.
    ///
    /// Throws only a cancellation, as ``trails(in:nearest:limit:)`` does.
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
        // Counts only, as for an area search, and never the name typed.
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

    /// The relations of `cell` in the area whose name answers `queryKey`,
    /// each measured from `center` and ranked by ``HikeNameMatch``.
    private static func candidates(
        in cell: TrailCellFile,
        named queryKey: String,
        locale: Locale,
        touching boxes: [CuratedTrailQuery.BoundingBox],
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
    ///
    /// Its extent is asked first, which settles most routes: one whose box
    /// stays out of the circle has no point in it. Only a route whose box
    /// reaches in has its points read, and one that lies inside answers at its
    /// first. A step between two points outside the circle that crosses it is
    /// not looked for: the circle is 25 km and more across, and a way's points
    /// stand metres apart.
    private static func reaches(
        _ candidate: CuratedTrailDecoding.CellCandidate,
        into area: CommunitySearchArea
    ) -> Bool {
        let center = area.coordinate
        let bounds = candidate.bounds
        // Tried a turn either way as well, so a box across the date line from
        // the circle's middle is measured the short way round.
        let nearestOfBox = [center.longitude, center.longitude - 360, center.longitude + 360]
            .map { longitude in
                RouteGeometry.distanceMeters(
                    from: center,
                    to: CLLocationCoordinate2D(
                        latitude: min(max(center.latitude, bounds.minlat), bounds.maxlat),
                        longitude: min(max(longitude, bounds.minlon), bounds.maxlon)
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

// MARK: - Reading the squares an area needs

nonisolated private extension TrailCellLibrary {
    /// The squares within reach of a search, as far as they could be read.
    struct Reading {
        /// The squares that could be read, in the order the area names them.
        var cells: [TrailCellFile]
        /// How many squares the area needs.
        var needed: Int
        /// How many of ``cells`` a downloaded area brought.
        var downloaded: Int
        /// How many squares were asked of the server.
        var asked: Int

        /// Whether every square the area needs was read.
        var isWhole: Bool { cells.count == needed }
    }

    /// The squares within reach of `boxes`: those a downloaded area brought,
    /// then those kept from earlier searches, then the rest from the server.
    /// `nil` when the squares do not reach the area: too many of them, or a
    /// server that lists none this build reads and none of the area's on this
    /// device. See ``TrailCellAnswer/uncovered``.
    func reading(reaching boxes: [CuratedTrailQuery.BoundingBox]) async throws -> Reading? {
        let names = Self.recordNames(reaching: boxes)
        guard !names.isEmpty, names.count <= Self.maximumCellsPerSearch else { return nil }

        let reading = try await reader.read(names)
        if reading.shortfall == .uncovered {
            // A server that lists no squares says nothing of the ones already
            // here, a download's above all, which were each read out of a set
            // that was the whole world: see ``TrailCellAnswer/partial(_:)``.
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

    /// The record names of every square within reach of `boxes`, each once, in
    /// the order the boxes first reach them.
    static func recordNames(reaching boxes: [CuratedTrailQuery.BoundingBox]) -> [String] {
        boxes.lazy
            .flatMap { box in
                TrailCellGrid.cells(
                    reaching: TrailCellBounds(south: box.south, west: box.west, north: box.north, east: box.east)
                )
            }
            .uniqued()
            .map(TrailCellGrid.recordName(for:))
    }
}
