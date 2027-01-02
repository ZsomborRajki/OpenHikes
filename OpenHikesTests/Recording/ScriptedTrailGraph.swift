//
//  ScriptedTrailGraph.swift
//  OpenHikesTests
//
//  The trail graph a suite scripts, in place of the tile server, Overpass and
//  the downloaded areas.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesShared
import Synchronization

/// Answers by region, as the app's own provider does: a region is kept once a
/// prefetch of it was answered, and only a kept one is read by
/// ``cachedGraph(covering:)``. A refused region is neither.
///
/// Every answer is settled as it is asked for and then waits at its gate, so
/// what a suite changes while one is held is in the next.
nonisolated final class ScriptedTrailGraph: TrailGraphProviding {
    private struct State {
        var graphs: [TrailGraphRegion: TrailGraph] = [:]
        var refusal: (any Error)?
        var refused: Set<TrailGraphRegion> = []
        var arrivals: [TrailGraphRegion: Date] = [:]
        var kept: Set<TrailGraphRegion> = []
        var asked: [TrailGraphRegion] = []
        var fetched: [TrailGraphRegion] = []
        var downloadsRead: [TrailGraphRegion] = []
        var reads = 0
        var held: Set<TrailGraphRegion> = []
        var releases = 0
    }

    /// Both are open until a suite closes one.
    let fetchGate = TestGate(isOpen: true)
    let readGate = TestGate(isOpen: true)

    private let whole: TrailGraph?
    private let rule: @Sendable (CLLocationCoordinate2D) -> TrailGraphRegion
    private let state: Mutex<State>

    /// `graph`, whole and kept from the start, wherever it is asked about.
    init(_ graph: TrailGraph) {
        whole = graph
        rule = Self.grid
        state = Mutex(State())
    }

    /// Regions of which none is kept yet. One that `graphs` leaves out has
    /// nothing mapped in it.
    ///
    /// - Parameters:
    ///   - refusal: what every prefetch fails with until ``comeBack()``.
    ///   - refused: the regions alone out of signal until then.
    ///   - downloaded: the regions a downloaded area holds.
    ///   - rule: which region a place is in, where that is not the app's grid.
    init(
        graphs: [TrailGraphRegion: TrailGraph] = [:],
        refusing refusal: (any Error)? = nil,
        refused: Set<TrailGraphRegion> = [],
        downloaded: Set<TrailGraphRegion> = [],
        by rule: @escaping @Sendable (CLLocationCoordinate2D) -> TrailGraphRegion = grid
    ) {
        whole = nil
        self.rule = rule
        let arrivals = Dictionary(uniqueKeysWithValues: downloaded.map { ($0, Date.distantPast) })
        state = Mutex(State(graphs: graphs, refusal: refusal, refused: refused, arrivals: arrivals))
    }

    private static let grid: @Sendable (CLLocationCoordinate2D) -> TrailGraphRegion = { coordinate in
        TrailGraphRegion(containing: coordinate, zoom: TrailGraphSquareGrid.regionZoom)
    }

    // MARK: What it was asked

    /// The region of every prefetch, refused ones and repeats included.
    var asked: [TrailGraphRegion] { state.withLock(\.asked) }
    /// The regions prefetches brought, in order: one already kept is not
    /// fetched again.
    var fetched: [TrailGraphRegion] { state.withLock(\.fetched) }
    /// The regions read out of a downloaded area.
    var downloadsRead: [TrailGraphRegion] { state.withLock(\.downloadsRead) }
    /// How many times ``cachedGraph(covering:)`` has answered.
    var reads: Int { state.withLock(\.reads) }
    /// The regions held for a recording as things stand.
    var held: Set<TrailGraphRegion> { state.withLock(\.held) }
    /// How many times it was asked to let go of its memory.
    var releases: Int { state.withLock(\.releases) }

    // MARK: What changes

    /// Nothing is refused any more. What was refused still has to be fetched.
    func comeBack() {
        state.withLock { state in
            state.refusal = nil
            state.refused = []
        }
    }

    /// `region` holds `graph` from now on, in an area that came down at
    /// `arrival` if one did, and is no longer refused.
    func hold(_ graph: TrailGraph, in region: TrailGraphRegion, downloadedAt arrival: Date? = nil) {
        state.withLock { state in
            state.graphs[region] = graph
            state.refused.remove(region)
            if let arrival { state.arrivals[region] = arrival }
        }
    }

    /// The downloaded area holding `region` went.
    func removeDownload(of region: TrailGraphRegion) {
        state.withLock { $0.arrivals[region] = nil }
    }

    /// `region` is no longer kept, and there is no signal to fetch it again.
    func lose(_ region: TrailGraphRegion) {
        state.withLock { state in
            state.kept.remove(region)
            state.refused.insert(region)
        }
    }

    // MARK: TrailGraphProviding

    func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion? {
        guard Mercator.isRepresentable(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        ) else { return nil }
        return rule(coordinate)
    }

    @concurrent
    func prefetch(around coordinate: CLLocationCoordinate2D) async throws {
        guard let region = region(containing: coordinate) else { return }
        let refusal: (any Error)? = state.withLock { state in
            state.asked.append(region)
            return state.refused.contains(region) ? URLError(.notConnectedToInternet) : state.refusal
        }
        await fetchGate.wait()
        if let refusal { throw refusal }
        try Task.checkCancellation()
        state.withLock { state in
            if state.kept.insert(region).inserted { state.fetched.append(region) }
        }
    }

    /// Merged in the order `coordinates` name the regions, `nil` where none
    /// of them is kept.
    @concurrent
    func cachedGraph(covering coordinates: [CLLocationCoordinate2D]) async -> TrailGraph? {
        let regions = firstCoordinatePerRegion(in: coordinates, limit: .max).compactMap(region(containing:))
        let graph = whole ?? state.withLock { state in
            TrailGraph.merged(regions.filter(state.kept.contains).map { state.graphs[$0] ?? .empty })
        }
        await readGate.wait()
        state.withLock { $0.reads += 1 }
        return graph
    }

    func isKept(around coordinate: CLLocationCoordinate2D) -> Bool {
        guard let region = region(containing: coordinate) else { return false }
        return whole != nil || state.withLock { $0.kept.contains(region) }
    }

    func downloadedGraph(around coordinate: CLLocationCoordinate2D) -> TrailGraph? {
        guard let region = region(containing: coordinate) else { return nil }
        return state.withLock { state in
            guard state.arrivals[region] != nil else { return nil }
            state.downloadsRead.append(region)
            return state.graphs[region] ?? .empty
        }
    }

    func downloadArrival(of region: TrailGraphRegion) -> Date? {
        state.withLock { $0.arrivals[region] }
    }

    func holdForRecording(_ regions: Set<TrailGraphRegion>) {
        state.withLock { $0.held = regions }
    }

    func releaseMemory() {
        state.withLock { $0.releases += 1 }
    }
}
