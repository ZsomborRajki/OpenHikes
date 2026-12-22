//
//  PlaceSquareLibrary.swift
//  OpenHikes
//
//  A place search answered from the pre-built squares: which squares the
//  search's boxes touch, the ones this device already holds — those a
//  downloaded area brought (``DownloadedSquares``), then those kept from
//  earlier searches — one request for the rest, and the places in them that
//  reach into the boxes. So a search over ground the hiker downloaded asks
//  nothing of the network, Overpass included, and answers with no signal.
//
//  **Reaching in is what Overpass answers.** Its box filter finds a way or a
//  relation by its members, so a campsite whose outline crosses the edge of
//  the map is found though its middle, where its pin stands, is off it. Each
//  place's box is kept for that, and tested here; and a place is filed under
//  every square its box touches, so the squares a search's boxes touch hold
//  every place that reaches into them (see ``PlaceSquareGrid``). The box is
//  the whole of an outline's corners, so a hut whose outline only comes close
//  is offered too: never fewer places than Overpass's answer, and at most a
//  campsite's corner more.
//
//  ``TrailPointSource`` asks this first and Overpass only when this has no
//  answer, on the terms ``TrailCellLibrary`` keeps for the day hikes and for
//  its reasons:
//
//  - ``PlaceSquareAnswer/places(_:)`` is every place of the kinds asked for in
//    the boxes, given only when the squares are the whole world and every
//    square the boxes touch was read or is known not to exist. An empty one
//    means nothing of those kinds is mapped there.
//  - ``PlaceSquareAnswer/uncovered`` is the squares not reaching the search:
//    no archive of them the tile server lists that this build reads, for a
//    search this device does not hold every square of. See
//    ``TrailCellFetch/Manifest``.
//  - ``PlaceSquareAnswer/unreachable`` is a square that should be readable
//    and was not.
//
//  Either of the last two sends the search to Overpass exactly as it went
//  before there were squares, so no answer is worse than it was. What no
//  answer costs is the wait for it first: on a connection too poor to bring
//  the squares, up to ``TrailCellLibrary/requestTimeout`` and
//  ``TrailCellLibrary/resourceTimeout``, the day hikes' own, before Overpass
//  is asked on the same connection.
//
//  **Asked on any network**, as Overpass was and as the day hikes' squares
//  are, because a search is something the hiker asked for. The hiking-routes
//  layer's squares are refused where a tile would be, because nobody asks for
//  those: see ``HikingRouteSquares``.
//
//  **What arrived is kept**, whatever the rest did, and so is a square with
//  no record in a set that is the whole world, as a square with no places in
//  it — see ``TrailCellStore``. What is kept, and what a download holds, is
//  also what ``keptPlaces(near:showing:limit:)`` reads, with no request at
//  all: what *Add Place* offers before its search answers, and what a
//  refused search draws, which is a download's places where a search reaches
//  past it, of the kinds switched on. A
//  square is read from the disk for each search rather than held in memory:
//  the largest, 16,478 places, decodes in 4 ms on a Mac, 44 in a Debug build,
//  and *Places Around Trail* asks one stretch at a time.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import os

/// What the pre-built squares had to say about a place search.
nonisolated enum PlaceSquareAnswer: Sendable {
    /// Every place in the boxes drawn as one of the symbols asked for, in no
    /// particular order.
    case places([TrailPlace])
    /// The squares do not reach this search, so nothing is known from them.
    case uncovered
    /// A square the search needs could not be read.
    case unreachable
}

/// The places' pre-built squares, read through a disk cache.
nonisolated struct PlaceSquareLibrary: Sendable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "PlaceSquares")

    /// The most squares one search may need and still be answered from them:
    /// one request's worth, the day hikes' — see
    /// ``TrailCellLibrary/maximumCellsPerRequest``.
    ///
    /// The widest place search, 20 km across, touches four squares at most
    /// short of 79°N, where a degree of longitude is still wider than it, and
    /// more than thirty-five only within a degree of a pole. There the search
    /// is Overpass's as it always was.
    static let maximumSquaresPerSearch = TrailCellLibrary.maximumCellsPerRequest

    /// How many squares are kept.
    ///
    /// A square is a degree each way and a search reads four at most, so this
    /// is the ground of a long trip's searches. The largest square measured
    /// is 229 KB, and the one around Berchtesgaden 146 KB; a third more once
    /// it is a file here. In `Caches`, where the system takes the lot back
    /// when it wants the room.
    static let maximumFiles = 100

    /// Where the files live for an ordinary launch: `Caches`, beside the day
    /// hikes' squares, for the reason ``TrailCellStore/defaultDirectory()``
    /// gives.
    static func defaultDirectory() -> URL? {
        FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("PlaceSquares", isDirectory: true)
    }

    /// The squares, asked for in one request: a search needs at most
    /// ``maximumSquaresPerSearch``. A launch with nowhere to keep them
    /// fetches them for every search, and breaks nothing.
    private let reader: SquareReader<PlaceSquareFile>

    /// - Parameter downloads: The squares downloaded areas hold, which the
    ///   app's launch reads out of ``OfflineCountryArchives/shared``: the
    ///   squares that reach an area and a margin round it as wide as a place
    ///   search reaches past the map. `nil` for a launch with none to read,
    ///   every suite's unless it passes some.
    /// - Parameter directory: Where fetched squares are kept between
    ///   launches. A suite passes one of its own, and must: the default is
    ///   the app's `Caches`. See *Deliberate test seams* in the repository
    ///   instructions.
    init(
        database: any TrailCellFetching,
        downloads: (any DownloadedSquares)? = nil,
        directory: URL? = Self.defaultDirectory(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        let empty = PlaceSquareFile(places: [])
        reader = SquareReader(
            set: .places,
            database: database,
            downloads: downloads,
            store: directory.map { TrailCellStore(directory: $0, maximumFiles: Self.maximumFiles, clock: clock) },
            empty: (file: empty, bytes: empty.encoded()),
            logger: Self.logger
        ) { _, bytes in try PlaceSquareFile(decoding: bytes) }
    }

    /// Every place the squares hold in `boxes` that is drawn as one of
    /// `symbols`, or why they cannot say.
    ///
    /// Throws only a cancellation, for the reason
    /// ``TrailCellLibrary/trails(in:nearest:limit:)`` does.
    @concurrent
    func places(
        in boxes: [CuratedTrailQuery.BoundingBox],
        showing symbols: Set<TrailPlaceSymbol>
    ) async throws -> PlaceSquareAnswer {
        let names = Self.recordNames(covering: boxes)
        guard !names.isEmpty, names.count <= Self.maximumSquaresPerSearch else { return .uncovered }
        let reading = try await reader.read(names)
        switch reading.shortfall {
        case nil:
            break

        case .uncovered:
            Self.logger.notice("The server lists no place squares this build reads, so they give no answer.")
            return .uncovered

        case .unreachable, .unreadable:
            Self.logger.notice("A place square could not be read, so the squares give no answer.")
            return .unreachable
        }
        let squares = names.compactMap { reading.files[$0] }
        let found = Self.places(in: squares, showing: symbols) { _, ground in
            boxes.contains { $0.overlaps(ground) }
        }
        // Counts only: which squares were read is where the hiker is looking.
        Self.logger.notice(
            """
            A place search read \(names.count, privacy: .public) squares, \
            \(reading.downloaded, privacy: .public) of them downloaded and \
            \(reading.asked, privacy: .public) fetched, and found \(found.count, privacy: .public) places.
            """
        )
        return .places(found)
    }

    /// The places drawn as one of `symbols` that the squares already on this
    /// device hold within `area`, a download's and those kept, nearest its
    /// middle first, asking for nothing.
    ///
    /// Every square held was read from a set that was the whole world, so for
    /// the ground it covers this is what a search would have answered, as it
    /// stood when the square was fetched or cut. Ground with no square held
    /// answers nothing, which is not a claim that nothing is there: see
    /// ``TrailPointSourcing/cachedPlaces(near:showing:limit:)`` for where
    /// this is used, why that is enough, and why the kinds are chosen before
    /// the nearest `limit`.
    @concurrent
    func keptPlaces(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>,
        limit: Int
    ) async -> [TrailPlace] {
        let names = Self.recordNames(covering: CuratedTrailQuery.searchBoxes(for: area))
        guard limit > 0, names.count <= Self.maximumSquaresPerSearch else { return [] }
        // By where the pin stands, as the store's places are: see
        // ``CommunitySearchArea/contains(_:)``.
        let squares = reader.held(names).files.values
        let inArea = Self.places(in: squares, showing: symbols) { pin, _ in
            area.contains(pin)
        }
        return TrailPointRanking.nearest(inArea, to: area.coordinate, limit: limit)
    }
}

// MARK: - Reading a square

nonisolated extension PlaceSquareLibrary {
    /// The places of `squares` that `isWanted` says yes to, given where each
    /// one's pin stands and the ground it covers, drawn as one of `symbols`
    /// and read as an Overpass answer's are — see
    /// ``TrailPointDecoding/place(elementType:id:latitude:longitude:tags:showing:)``.
    ///
    /// A place filed under more than one of them is offered once. Where a
    /// place is is asked first: a busy square holds thousands, and a search
    /// wants the few in its boxes.
    static func places(
        in squares: some Sequence<PlaceSquareFile>,
        showing symbols: Set<TrailPlaceSymbol>,
        where isWanted: (_ pin: CLLocationCoordinate2D, _ ground: CuratedTrailQuery.BoundingBox) -> Bool
    ) -> [TrailPlace] {
        var offered: Set<Filed> = []
        var found: [TrailPlace] = []
        for square in squares {
            let scale = Double(square.coordinateScale)
            for place in square.places {
                let pin = CLLocationCoordinate2D(
                    latitude: Double(place.point.latitude) / scale,
                    longitude: Double(place.point.longitude) / scale
                )
                let ground = CuratedTrailQuery.BoundingBox(
                    south: Double(place.box.south) / scale,
                    west: Double(place.box.west) / scale,
                    north: Double(place.box.north) / scale,
                    east: Double(place.box.east) / scale
                )
                guard isWanted(pin, ground),
                      offered.insert(Filed(element: place.element, id: place.id)).inserted,
                      let read = TrailPointDecoding.place(
                          elementType: place.element.name,
                          id: place.id,
                          latitude: pin.latitude,
                          longitude: pin.longitude,
                          tags: place.tags,
                          showing: symbols
                      )
                else { continue }
                found.append(read)
            }
        }
        return found
    }

    /// Which element a place is, which is what one filed under two squares
    /// has in both.
    private struct Filed: Hashable {
        var element: PlaceSquareFile.Element
        var id: Int64
    }

    /// The record names of every square `boxes` touch, each once, where the
    /// first box to touch it put it.
    static func recordNames(covering boxes: [CuratedTrailQuery.BoundingBox]) -> [String] {
        boxes.lazy
            .flatMap { box in
                PlaceSquareGrid.squares(
                    covering: TrailCellBounds(south: box.south, west: box.west, north: box.north, east: box.east)
                )
            }
            .uniqued()
            .map(PlaceSquareGrid.recordName(for:))
    }
}

nonisolated private extension CuratedTrailQuery.BoundingBox {
    /// Whether `ground` reaches into the box, edges included, as Overpass's
    /// own box filter has it.
    func overlaps(_ ground: Self) -> Bool {
        ground.south <= north && south <= ground.north && ground.west <= east && west <= ground.east
    }
}
