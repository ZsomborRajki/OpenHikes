//
//  TrailPointStore.swift
//  OpenHikes
//
//  The places Overpass has already told this device about, kept on disk: what
//  *Add Place* offers before its search answers, and what a refused search
//  draws. Refusals are common: on the day it was measured, three of five first
//  attempts came back `504`.
//
//  **It claims nothing about which areas were searched**, so it is read only
//  where the alternative is nothing. An index of the boxes searched would save
//  requests, but a box that only overlaps the one asked about would answer in
//  part and look whole.
//

import CoreLocation
import Foundation
import OpenHikesData

nonisolated extension TrailPlaceOSM {
    /// Filtered, because the type comes from the network: a `/` or a `..` in it
    /// would be a path outside the directory.
    var fileNameStem: String {
        let kind = elementType.lowercased().filter { $0.isASCII && $0.isLetter }
        return "\(kind.isEmpty ? "element" : kind)-\(elementID)"
    }
}

nonisolated struct TrailPointStore: Sendable {
    /// Two of the densest searches (``TrailPointQuery/maximumRadiusMeters``).
    /// That is enough for the valley that answered an hour ago, and a refused
    /// search reads every file in the directory.
    static let maximumFiles = 1200

    static func defaultDirectory() -> URL? {
        OverpassCache.folder("TrailPoints")
    }

    private let files: OverpassFileStore<TrailPlace>

    init(directory: URL, clock: @escaping @Sendable () -> Date) {
        files = OverpassFileStore(directory: directory, maximumFiles: Self.maximumFiles, clock: clock)
    }
}

nonisolated extension TrailPointStore {
    func save(_ found: [TrailPlace]) {
        files.save(found.compactMap { place in
            place.osm.map { (name: $0.fileNameStem, value: place) }
        })
    }

    /// Stored places within `area` drawn as one of `symbols` or as none,
    /// nearest its center first. ``TrailPointRanking`` then chooses among them
    /// by the line, so a caller asks for more than it will draw.
    func places(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>,
        limit: Int
    ) -> [TrailPlace] {
        files.values(near: area, limit: limit, at: \.clCoordinate) { place in
            place.symbol.map(symbols.contains) ?? true
        }
    }
}
