//
//  GPXImport+Contents.swift
//  OpenHikes
//
//  What ``GPXImport/loadAll(from:limits:)`` hands back, and how many of its
//  places and photographs an import keeps.
//

import Algorithms

nonisolated extension GPXImport {
    /// Each track holds every place and photograph it takes. The caps are spent
    /// later, by ``placesKept(of:)`` and ``photographsKept(of:)``, so that what
    /// they cut can be counted.
    struct Contents: Sendable {
        let tracks: [Track]
        /// Loose waypoints left out for lying on none of them (``GPXTrackSplit``).
        var unplacedWaypoints = 0
    }

    /// How many of each track's places one import of `tracks` keeps: the
    /// file's first ``maximumPlaces`` among all of theirs. Asked of the tracks
    /// the hiker chose, never of the whole file.
    static func placesKept(of tracks: [Track]) -> [Int] {
        kept(of: tracks.map(\.numberedPlaces), upTo: maximumPlaces)
    }

    /// The same of their photographs, up to ``maximumPhotographs``.
    static func photographsKept(of tracks: [Track]) -> [Int] {
        kept(of: tracks.map(\.numberedPhotographs), upTo: maximumPhotographs)
    }

    private static func kept<Element>(of lists: [[(offset: Int, element: Element)]], upTo limit: Int) -> [Int] {
        let earliest = lists.flatMap { $0.prefix(limit + 1).map(\.offset) }.min(count: limit + 1)
        guard earliest.count > limit else { return lists.map(\.count) }
        // The first one past the cap. A track's offsets rise, so what it keeps
        // is the start of its own.
        let firstCut = earliest[limit]
        return lists.map { list in list.prefix { $0.offset < firstCut }.count }
    }
}
