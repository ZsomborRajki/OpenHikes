//
//  GridTrailGraphProvider.swift
//  OpenHikesTests
//
//  A trail-graph provider over the app's own z12 region grid, for the
//  suites about which regions a drawn leg's corridor names.
//

import CoreLocation
import Foundation
@testable import OpenHikes

/// The app's z12 region grid, each region answering with a graph of its own
/// once it has been fetched, and remembering the order it was fetched in.
///
/// What the stubs in `TrailGraphProviderStubs.swift` cannot show: which of
/// the real grid's regions a leg's corridor names. A region never fetched is
/// one the cache does not hold, as in ``OverpassTrailGraphProvider``.
actor GridTrailGraphProvider: TrailGraphProviding {
    private let graphs: [TrailGraphRegion: TrailGraph]
    private var fetched: [TrailGraphRegion] = []

    init(graphs: [TrailGraphRegion: TrailGraph]) {
        self.graphs = graphs
    }

    nonisolated func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion? {
        let zoom = TrailGraphSquareGrid.regionZoom
        let count = 1 << zoom
        return TrailGraphRegion(
            zoom: zoom,
            x: SlippyTileMath.wrap(SlippyTileMath.tileX(coordinate.longitude, z: zoom), to: count),
            y: SlippyTileMath.clamp(SlippyTileMath.tileY(coordinate.latitude, z: zoom), to: count)
        )
    }

    func prefetch(around coordinate: CLLocationCoordinate2D) {
        guard let region = region(containing: coordinate), !fetched.contains(region) else { return }
        fetched.append(region)
    }

    /// Every fetched region the coordinates name, merged in the order they
    /// were fetched.
    func cachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> TrailGraph? {
        let named = Set(coordinates.compactMap(region(containing:)))
        var merged: TrailGraph?
        for region in fetched where named.contains(region) {
            guard let graph = graphs[region] else { continue }
            merged = merged?.merging(graph) ?? graph
        }
        return merged
    }

    func hasCompleteCachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> Bool {
        Set(coordinates.compactMap(region(containing:))).isSubset(of: fetched)
    }

    func fetchedRegions() -> [TrailGraphRegion] {
        fetched
    }
}
