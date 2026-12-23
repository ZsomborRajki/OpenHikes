//
//  CuratedTrailStore.swift
//  OpenHikes
//
//  The curated routes this device has downloaded, kept on disk, one file a
//  relation.
//
//  A relation Overpass has nothing to draw for is remembered in
//  ``CuratedTrailSource``'s memory and never here. What mends a route too
//  fragmented to assemble is an edit to OpenStreetMap, and a file saying there
//  is nothing would outlast the edit.
//

import CoreLocation
import Foundation

/// A value with no lock, although a refused search can read every file while a
/// route is saved: see ``OverpassFileStore``.
nonisolated struct CuratedTrailStore: Sendable {
    /// Eight pages of an ordinary search's results, and four of a wide one's. A
    /// route's line is 10–30 KB of JSON, so this is a few megabytes.
    static let maximumFiles = 200

    static func defaultDirectory() -> URL? {
        OverpassCache.folder("CuratedTrails")
    }

    private let files: OverpassFileStore<CuratedTrail>

    init(directory: URL, clock: @escaping @Sendable () -> Date) {
        files = OverpassFileStore(directory: directory, maximumFiles: Self.maximumFiles, clock: clock)
    }
}

nonisolated extension CuratedTrailStore {
    func trail(of relationID: Int64) -> CuratedTrail? {
        files.value(named: Self.fileName(for: relationID))
    }

    func save(_ trails: [CuratedTrail]) {
        files.save(trails.map { (name: Self.fileName(for: $0.relationID), value: $0) })
    }

    /// Stored routes whose pin stands within `area`, nearest first: what a
    /// refused search draws, beside the ``CuratedTrailOutage`` that says so.
    /// Never an area's answer, because nothing records which areas were listed.
    ///
    /// By the pin (``TrailCellBounds/centerCoordinate``), so that a trail the
    /// list offers is one the map can show.
    func trails(near area: CommunitySearchArea, limit: Int) -> [CuratedTrail] {
        files.values(near: area, limit: limit, at: \.coordinate)
    }

    private static func fileName(for relationID: Int64) -> String {
        "relation-\(relationID)"
    }
}
