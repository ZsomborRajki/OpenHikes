//
//  StorageBreakdown.swift
//  OpenHikes
//
//  What the app keeps on this device, as the four amounts the storage page
//  lists and the one bar it draws them on. A value apart from
//  ``StorageSettings``, because no hosted suite runs arithmetic in a view
//  body.
//

import Foundation

nonisolated struct StorageBreakdown: Equatable, Sendable {
    /// In the order the page lists them and the bar draws them: what was
    /// downloaded on purpose first, and the cache, which the system may take
    /// back, last.
    enum Part: CaseIterable, Sendable {
        /// The countries downloaded under *Offline Maps*.
        case offlineMaps
        /// The tiles auto-save kept around the hikes.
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
    /// A part with nothing in it takes none. One with anything in it is raised
    /// to ``smallestShare`` first, so that a few megabytes beside a country of
    /// gigabytes can still be seen, and then every share is scaled to fill the
    /// bar.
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
