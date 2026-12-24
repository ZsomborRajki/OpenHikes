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
/// one the cache does not hold, as in ``OverpassTrailGraphProvider``. A
/// region in `downloads` is also read off the device, as a downloaded area's
/// is past the network's budget, without being fetched or kept.
actor GridTrailGraphProvider: TrailGraphProviding {
    private let graphs: [TrailGraphRegion: TrailGraph]
    private let downloads: Set<TrailGraphRegion>
    private var fetched: [TrailGraphRegion] = []
    private var readFromDownloads: [TrailGraphRegion] = []

    init(graphs: [TrailGraphRegion: TrailGraph], downloads: Set<TrailGraphRegion> = []) {
        self.graphs = graphs
        self.downloads = downloads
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

    func isKept(around coordinate: CLLocationCoordinate2D) -> Bool {
        guard let region = region(containing: coordinate) else { return false }
        return fetched.contains(region)
    }

    func downloadedGraph(around coordinate: CLLocationCoordinate2D) -> TrailGraph? {
        guard let region = region(containing: coordinate), downloads.contains(region) else { return nil }
        readFromDownloads.append(region)
        return graphs[region]
    }

    func fetchedRegions() -> [TrailGraphRegion] {
        fetched
    }

    /// The regions read off the device rather than fetched, in the order
    /// they were read.
    func downloadedRegions() -> [TrailGraphRegion] {
        readFromDownloads
    }
}
