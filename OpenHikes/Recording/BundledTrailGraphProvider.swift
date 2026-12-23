//
//  BundledTrailGraphProvider.swift
//  OpenHikes
//
//  A trail graph that ships with the app, so that trail matching answers a UI
//  test the same way every run. Reachable only through the
//  `--ui-test-trail-graph=` launch argument.

import CoreLocation
import Foundation

nonisolated struct BundledTrailGraphProvider: TrailGraphProviding {
    private let graph: TrailGraph

    init?(fixtureName: String, bundle: Bundle = .main) {
        guard let url = bundle.url(
            forResource: fixtureName,
            withExtension: "json"
        ),
            let data = try? Data(contentsOf: url),
            let decoded = try? JSONDecoder().decode(TrailGraph.self, from: data),
            !decoded.isEmpty else { return nil }
        graph = decoded
    }

    /// No regions: the fixture covers wherever the test walks.
    func region(
        containing coordinate: CLLocationCoordinate2D
    ) -> TrailGraphRegion? {
        nil
    }

    func prefetch(around coordinate: CLLocationCoordinate2D) {
        // The graph is already on disk.
    }

    func cachedGraph(
        covering coordinates: [CLLocationCoordinate2D]
    ) -> TrailGraph? {
        graph
    }

    /// Always complete: the fixture is the whole world this provider knows.
    func hasCompleteCachedGraph(
        covering coordinates: [CLLocationCoordinate2D]
    ) -> Bool {
        true
    }
}
