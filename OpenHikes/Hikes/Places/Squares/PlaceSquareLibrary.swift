//
//  PlaceSquareLibrary.swift
//  OpenHikes
//
//  A place search answered from the pre-built squares: those a downloaded area
//  brought (``DownloadedSquares``), then those kept from earlier searches, then
//  the rest from the tile server. ``TrailPointSource`` asks Overpass only where
//  this has no answer. Asked on any network, because the hiker asked for the
//  search.
//
//  **A place is found by its box and not by its pin**, as Overpass finds one by
//  its members: a campsite that reaches into the map is offered though its
//  middle is off it. A box is wider than its outline, so a place that only
//  comes close is offered too. ``PlaceSquareGrid`` says why the squares a
//  search touches hold every such place.
//
//  A square is read from the disk for each search and not held in memory: the
//  largest, 16,478 places, decodes in 4 ms on a Mac and 44 in a Debug build,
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
    /// particular order. None means that nothing of those kinds is mapped
    /// there, because every square the boxes touch was read or has no tile.
    case places([TrailPlace])
    /// The squares do not reach this search: the server lists none this build
    /// reads, or it needs too many.
    case uncovered
    /// A square the search needs could not be read.
    case unreachable
}

nonisolated struct PlaceSquareLibrary: Sendable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "PlaceSquares")

    /// One request's worth, because ``reader`` asks for all of them at once.
    /// The widest place search, 20 km across, touches four at most short of
    /// 79°N, and more than this only within a degree of a pole, where Overpass
    /// is asked.
    static let maximumSquaresPerSearch = TrailCellLibrary.maximumCellsPerRequest

    /// The ground of a long trip's searches, at up to four squares each. The
    /// largest square is 229 KB, and a third more once it is a file here.
    static let maximumFiles = 100

    static func defaultDirectory() -> URL? {
        OverpassCache.folder("PlaceSquares")
    }

    private let reader: SquareReader<PlaceSquareFile>

    /// - Parameter directory: Where fetched squares are kept between launches.
    ///   A suite must pass one of its own: the default is the app's `Caches`.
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

    /// Every place that reaches into `boxes` and is drawn as one of `symbols`,
    /// or why the squares cannot say. Throws only a cancellation.
    @concurrent
    func places(
        in boxes: [TrailCellBounds],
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

    /// The places within `area` in the squares this device already holds,
    /// nearest its middle first, asking for nothing: what *Add Place* offers
    /// before its search answers, and what a refused search draws. Ground with
    /// no square held answers nothing, which does not say nothing is there.
    @concurrent
    func keptPlaces(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>,
        limit: Int
    ) async -> [TrailPlace] {
        let names = Self.recordNames(covering: CuratedTrailQuery.searchBoxes(for: area))
        guard limit > 0, names.count <= Self.maximumSquaresPerSearch else { return [] }
        // By the pin and not the box, as ``TrailPointStore``'s places are.
        let squares = reader.held(names).files.values
        let inArea = Self.places(in: squares, showing: symbols) { pin, _ in
            area.contains(pin)
        }
        return TrailPointRanking.nearest(inArea, to: area.coordinate, limit: limit)
    }
}

// MARK: - Reading a square

nonisolated extension PlaceSquareLibrary {
    /// The places of `squares` that `isWanted` says yes to, each offered once
    /// however many squares it is filed under. Where a place is comes before
    /// its tags, because a busy square holds thousands and a search wants few.
    static func places(
        in squares: some Sequence<PlaceSquareFile>,
        showing symbols: Set<TrailPlaceSymbol>,
        where isWanted: (_ pin: CLLocationCoordinate2D, _ ground: TrailCellBounds) -> Bool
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
                let ground = TrailCellBounds(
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

    /// What a place filed under two squares has in both.
    private struct Filed: Hashable {
        var element: PlaceSquareFile.Element
        var id: Int64
    }

    static func recordNames(covering boxes: [TrailCellBounds]) -> [String] {
        boxes.lazy
            .flatMap(PlaceSquareGrid.squares(covering:))
            .uniqued()
            .map(PlaceSquareGrid.recordName(for:))
    }
}

nonisolated private extension TrailCellBounds {
    /// Edges included, as in Overpass's own box filter.
    func overlaps(_ ground: Self) -> Bool {
        ground.south <= north && south <= ground.north && ground.west <= east && west <= ground.east
    }
}
