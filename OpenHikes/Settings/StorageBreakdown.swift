//
//  StorageBreakdown.swift
//  OpenHikes
//
//  What the app keeps on this device, as the four amounts the storage page
//  lists and the one bar it draws them on.
//
//  A value apart from ``StorageSettings`` because how a bar is divided is
//  arithmetic, and arithmetic in a view body is run by no hosted suite: a
//  country download is gigabytes and a map cache a few megabytes, so drawn
//  to scale the smaller parts would be slivers nobody could see, and the
//  rule that keeps them visible is the kind that is easy to get wrong.
//

import Foundation

nonisolated struct StorageBreakdown: Equatable, Sendable {
    /// The four things measured, in the order the page lists them and the
    /// bar draws them: what was downloaded on purpose first, and the cache,
    /// which the system may take back, last.
    enum Part: CaseIterable, Sendable {
        /// The countries downloaded under *Offline Maps*.
        case offlineMaps
        /// The tiles the hikes keep: a route's download and what auto-save
        /// kept around a hike.
        case hikeMaps
        /// The hikes' photographs, thumbnails included.
        case photos
        /// Tiles the map drew that no hike claims.
        case mapCache
    }

    var offlineMaps: Int64
    var hikeMaps: Int64
    var photos: Int64
    var mapCache: Int64

    var total: Int64 { offlineMaps + hikeMaps + photos + mapCache }

    func bytes(of part: Part) -> Int64 {
        switch part {
        case .offlineMaps: offlineMaps
        case .hikeMaps: hikeMaps
        case .photos: photos
        case .mapCache: mapCache
        }
    }

    /// The smallest share of the bar a part that holds anything is drawn at,
    /// before the shares are brought back to a whole.
    static let smallestShare = 0.02

    /// How much of the bar `part` takes, from 0 to 1. The shares of all four
    /// add up to 1, or to 0 when nothing is stored.
    ///
    /// A part with nothing in it takes none. One with anything in it is
    /// raised to ``smallestShare`` first, so a cache of a few megabytes
    /// beside a country of gigabytes is still a segment that can be seen,
    /// and then every share is scaled so that they fill the bar again. The
    /// bar is a picture of what is there; the figures beside it are exact.
    func share(of part: Part) -> Double {
        let raised = Part.allCases.map { raisedShare(of: $0) }
        let whole = raised.reduce(0, +)
        guard whole > 0 else { return 0 }
        return raisedShare(of: part) / whole
    }

    private func raisedShare(of part: Part) -> Double {
        let bytes = bytes(of: part)
        guard bytes > 0, total > 0 else { return 0 }
        return max(Double(bytes) / Double(total), Self.smallestShare)
    }
}
