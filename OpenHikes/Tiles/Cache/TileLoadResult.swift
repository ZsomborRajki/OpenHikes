//
//  TileLoadResult.swift
//  OpenHikes
//
//  What a tile load came to. Tells a request that failed from one the network
//  policy refused, and a current tile from saved coverage drawn ahead of its
//  refresh.
//

import Foundation
import UIKit

/// Why an uncached tile load did or did not produce an image.
nonisolated enum TileLoadDisposition: Sendable {
    case failed
    case loaded
    /// Saved coverage past its age, drawn as it is, with its refresh still to
    /// be asked for. Only ``TileCache/loadStoredTileResult(forKey:)`` answers
    /// this.
    case stale
    case suppressed
}

/// The image a tile load returned, if any, and why there is none.
nonisolated enum TileLoadResult: Sendable {
    case failed
    case loaded(UIImage)
    /// See ``TileLoadDisposition/stale``.
    case stale(UIImage)
    case suppressed

    var image: UIImage? {
        switch self {
        case let .loaded(image), let .stale(image): image
        case .failed, .suppressed: nil
        }
    }

    var disposition: TileLoadDisposition {
        switch self {
        case .failed: .failed
        case .loaded: .loaded
        case .stale: .stale
        case .suppressed: .suppressed
        }
    }
}

nonisolated extension TileCache {
    /// Loads a tile for display, for a caller that needs only the image.
    @concurrent
    @discardableResult func loadTile(forKey key: String) async -> UIImage? {
        await loadTileResult(forKey: key).image
    }
}
