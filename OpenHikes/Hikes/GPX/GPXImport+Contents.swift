//
//  GPXImport+Contents.swift
//  OpenHikes
//
//  What ``GPXImport/loadAll(from:limits:)`` hands back, and how many of its
//  places an import keeps.
//

import Algorithms

nonisolated extension GPXImport {
    /// Each track holds every place it takes. The cap is spent later, by
    /// ``placesKept(of:)``, so that what it cuts can be counted.
    struct Contents: Sendable {
        var tracks: [Track]
        /// Loose waypoints left out for lying on none of them (``GPXTrackSplit``).
        var unplacedWaypoints = 0
    }

    /// How many of each track's places one import of `tracks` keeps: the
    /// file's first ``maximumPlaces`` among all of theirs. Asked of the tracks
    /// the hiker chose, never of the whole file.
    static func placesKept(of tracks: [Track]) -> [Int] {
        let earliest = tracks.flatMap { $0.placeOffsets.prefix(maximumPlaces + 1) }
            .min(count: maximumPlaces + 1)
        guard earliest.count > maximumPlaces else { return tracks.map(\.placeOffsets.count) }
        // The first place past the cap. ``Track/placeOffsets`` rise, so what
        // each track keeps is the start of its own.
        let firstCut = earliest[maximumPlaces]
        return tracks.map { track in track.placeOffsets.prefix(while: { $0 < firstCut }).count }
    }
}
