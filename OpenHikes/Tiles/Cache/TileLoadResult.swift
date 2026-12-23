//
//  TileLoadResult.swift
//  OpenHikes
//
//  What a tile load came to. Tells a request that failed from one the network
//  policy refused, and a current tile from saved coverage drawn ahead of its
//  refresh.
//

import Foundation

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
nonisolated enum TileLoadResult {
    case failed
    case loaded(TileImage)
    /// See ``TileLoadDisposition/stale``.
    case stale(TileImage)
    case suppressed

    var image: TileImage? {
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

#if canImport(UIKit)
// Checked, because `UIImage` is declared `NS_SWIFT_SENDABLE`.
extension TileLoadResult: Sendable {}
#elseif canImport(AppKit)
// `NSImage` is not, so unchecked: the tile is never written to once decoded.
// Nothing builds this today.
extension TileLoadResult: @unchecked Sendable {}
#endif

nonisolated extension TileCache {
    /// Loads a tile for display, for a caller that needs only the image.
    @concurrent
    @discardableResult func loadTile(forKey key: String, url: URL) async -> TileImage? {
        await loadTileResult(forKey: key, url: url).image
    }
}
