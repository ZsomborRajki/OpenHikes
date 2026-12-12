//
//  HikeRecorderTests+GapDownloads.swift
//  OpenHikesTests
//
//  A stretch with no fixes across ground the hiker downloaded is bridged
//  from the download at Stop, with or without a connection. Fetching the
//  regions a lost stretch runs through is a request, and answers to
//  ``TileNetworkPolicy``, to Stop's cap and to its budget; reading a region a
//  downloaded area holds is a read off the device, and answers to none of
//  them. Stop asked the policy first, so with the network refused it never
//  looked at the downloads, and the stretch was saved straight.
//
//  The stretch is ``TrailLegRouterCornerTests``' leg: 1.36 km from the
//  north-west of the four z12 regions meeting at 0°, 0° to the south-east
//  one, through the south-west one, which neither fix is in. The path
//  between the fixes is three ways, every one of which crosses the
//  south-west region, so that region alone holds the whole path, as the
//  routing archive files a way in every region it crosses.
//
//  Through the app's own provider and squares, with a download, a tile
//  server and Overpass standing in, never the network — see *Deliberate
//  test seams*.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import SwiftData
import Synchronization
import Testing

/// The corner stretch, its regions and the path across it.
private enum CornerGap {
    static let beforeLatitude = 0.003
    static let beforeLongitude = -0.007
    static let firstBendLatitude = -0.001
    static let firstBendLongitude = -0.004
    static let secondBendLatitude = -0.003
    static let secondBendLongitude = -0.001
    static let afterLatitude = -0.004
    static let afterLongitude = 0.003
    /// How near a point of the saved line has to be to a bend to be on it,
    /// in degrees: a square holds a position to a millionth of one.
    static let tolerance = 1e-7

    /// The fix before the stretch, in the north-west region, and the one
    /// after it, in the south-east one: the path's ends.
    static let before = CLLocationCoordinate2D(latitude: beforeLatitude, longitude: beforeLongitude)
    static let after = CLLocationCoordinate2D(latitude: afterLatitude, longitude: afterLongitude)
    /// The path's two bends, both in the south-west region.
    static let bends = [
        CLLocationCoordinate2D(latitude: firstBendLatitude, longitude: firstBendLongitude),
        CLLocationCoordinate2D(latitude: secondBendLatitude, longitude: secondBendLongitude),
    ]
    /// The path's nodes in order, numbered from 1.
    static let path = [before] + bends + [after]

    static let northWest = TrailGraphRegion(containing: before, zoom: TrailGraphSquareGrid.regionZoom)
    static let southWest = TrailGraphRegion(containing: bends[0], zoom: TrailGraphSquareGrid.regionZoom)
    static let southEast = TrailGraphRegion(containing: after, zoom: TrailGraphSquareGrid.regionZoom)
    static let southWestName = RoutingGraphArchive.squareName(
        for: TrailGraphSquare(x: southWest.x, y: southWest.y)
    )
    static let southWestCenter = SlippyTileMath.center(z: southWest.zoom, x: southWest.x, y: southWest.y)

    /// The south-west region as the routing archive holds it: the three ways
    /// of the path, each of which crosses it.
    static var pathSquare: Data {
        let nodes = path.indices.map { index in
            TrailGraphSquareLibraryTests.node(Int64(index + 1), path[index].latitude, path[index].longitude)
        }
        let ways = nodes.indices.dropLast().map { index in
            TrailGraphSquareFile.Way(
                id: Int64(index + 1),
                highway: "path",
                tags: [.name: "Valley Path"],
                nodes: [nodes[index], nodes[index + 1]]
            )
        }
        return TrailGraphSquareFile(ways: ways).encoded()
    }

    /// The south-west region as the server had it before the area came
    /// down: one way, numbered after the path's, straight from the path's
    /// first node to its last, which OpenStreetMap has since taken out.
    static var shortcutSquare: Data {
        let last = Int64(path.count)
        let shortcut = TrailGraphSquareFile.Way(
            id: last,
            highway: "path",
            tags: [.name: "Old Shortcut"],
            nodes: [
                TrailGraphSquareLibraryTests.node(1, before.latitude, before.longitude),
                TrailGraphSquareLibraryTests.node(last, after.latitude, after.longitude),
            ]
        )
        return TrailGraphSquareFile(ways: [shortcut]).encoded()
    }

    /// The north-west region as the server had it before the area came
    /// down: the path's first way, which runs on into the south-west region,
    /// tagged as a street.
    static var firstWayAsStreetSquare: Data {
        let street = TrailGraphSquareFile.Way(
            id: 1,
            highway: "residential",
            tags: [.name: "Valley Road"],
            nodes: [
                TrailGraphSquareLibraryTests.node(1, before.latitude, before.longitude),
                TrailGraphSquareLibraryTests.node(2, bends[0].latitude, bends[0].longitude),
            ]
        )
        return TrailGraphSquareFile(ways: [street]).encoded()
    }

    /// Whether `route` runs through both bends, in the south-west region.
    static func followsThePath(_ route: [RouteCoordinate]) -> Bool {
        bends.allSatisfy { bend in
            route.contains { point in
                point.latitude.isApproximatelyEqual(to: bend.latitude, absoluteTolerance: tolerance)
                    && point.longitude.isApproximatelyEqual(to: bend.longitude, absoluteTolerance: tolerance)
            }
        }
    }
}

/// Overpass with no signal: every request fails as a phone's does, and is
/// counted.
nonisolated private final class GapOverpass: Sendable {
    private let count = Mutex(0)

    var requests: Int { count.withLock { $0 } }

    func respond() throws -> OverpassHTTPResponse {
        count.withLock { $0 += 1 }
        throw URLError(.notConnectedToInternet)
    }
}

/// The real z12 grid with no signal until ``reconnect()``, over ground a
/// download holds part of: a region it holds is read off the device, with
/// nothing in it, and every prefetch once the signal is back is logged by
/// region.
private actor PartlyDownloadedTrailGraphProvider: TrailGraphProviding {
    private let held: Set<TrailGraphRegion>
    private var isConnected = false
    private var fetched: [TrailGraphRegion] = []
    private var read: [TrailGraphRegion] = []

    init(holding held: Set<TrailGraphRegion>) {
        self.held = held
    }

    nonisolated func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion? {
        TrailGraphRegion(containing: coordinate, zoom: TrailGraphSquareGrid.regionZoom)
    }

    func prefetch(around coordinate: CLLocationCoordinate2D) throws {
        guard isConnected else { throw URLError(.notConnectedToInternet) }
        if let region = region(containing: coordinate) { fetched.append(region) }
    }

    func cachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> TrailGraph? {
        nil
    }

    func hasCompleteCachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> Bool {
        false
    }

    func downloadedGraph(around coordinate: CLLocationCoordinate2D) -> TrailGraph? {
        guard let region = region(containing: coordinate), held.contains(region) else { return nil }
        read.append(region)
        return .empty
    }

    func reconnect() {
        isConnected = true
    }

    func fetchedRegions() -> [TrailGraphRegion] {
        fetched
    }

    func readRegions() -> [TrailGraphRegion] {
        read
    }
}

extension HikeRecorderTests {
    @Test("Stop bridges a lost stretch from a downloaded region with the network refused, and asks no one")
    func stopBridgesAGapFromADownloadOffline() async throws {
        let crossed = [CornerGap.northWest, CornerGap.southWest, CornerGap.southEast]
        try #require(Set(crossed).count == 3, "three regions, and neither fix in the south-west one")
        try #require(TrailGraphCorridor.regions(from: CornerGap.before, to: CornerGap.after, limit: 4) == crossed)
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let overpass = GapOverpass()
        let provider = cornerGapProvider(
            database: database,
            downloads: StubDownloadedRegions([CornerGap.southWestName: CornerGap.pathSquare]),
            overpass: overpass
        )
        let recorder = try await recordCornerGap(over: provider)

        let asked = (server: database.requests.count, overpass: overpass.requests)
        let hike = try await recorder.stop()

        #expect(CornerGap.followsThePath(hike.route), "the stretch follows the path through the south-west region")
        #expect(database.requests.count == asked.server, "Stop asked the tile server nothing")
        #expect(overpass.requests == asked.overpass, "Stop asked Overpass nothing")
    }

    /// The provider kept the region from the server, holding a way that has
    /// since gone, and then the area came down without it: Stop draws the
    /// stretch from the download alone, rather than from the kept copy, or
    /// from the two merged.
    @Test("Stop bridges a lost stretch from a download, not from a copy of the region kept from before it came")
    func stopBridgesAGapFromADownloadOverAKeptCopy() async throws {
        let database = StubTrailCellDatabase(cells: [CornerGap.southWestName: .found(CornerGap.shortcutSquare)])
        let downloads = StubDownloadedRegions()
        let provider = cornerGapProvider(database: database, downloads: downloads, overpass: GapOverpass())
        try await provider.prefetch(around: CornerGap.southWestCenter)
        let kept = try await provider.cachedGraph(covering: [CornerGap.southWestCenter])
        try #require(kept?.edges.map(\.name) == ["Old Shortcut"])
        clock.advance(by: 60)
        downloads.install(CornerGap.pathSquare, as: CornerGap.southWestName, at: clock.now)
        clock.advance(by: 60)
        database.fail(with: URLError(.notConnectedToInternet))
        let recorder = try await recordCornerGap(over: provider)

        let hike = try await recorder.stop()

        #expect(CornerGap.followsThePath(hike.route), "the stretch follows the path the download holds")
    }

    /// The provider kept the north-west region from the server, which no
    /// download holds, with the path's first way, which runs on into the
    /// south-west region, as a street. The download's copy of that way, a
    /// path, is the one Stop reads, or the stretch has no trail to follow
    /// out of the north-west region.
    @Test("Stop keeps a download's copy of a way over the copy the provider kept of a region beside it")
    func stopKeepsTheDownloadsCopyOfAWay() async throws {
        let northWestName = RoutingGraphArchive.squareName(
            for: TrailGraphSquare(x: CornerGap.northWest.x, y: CornerGap.northWest.y)
        )
        let database = StubTrailCellDatabase(cells: [northWestName: .found(CornerGap.firstWayAsStreetSquare)])
        let provider = cornerGapProvider(
            database: database,
            downloads: StubDownloadedRegions([CornerGap.southWestName: CornerGap.pathSquare]),
            overpass: GapOverpass()
        )
        try await provider.prefetch(around: CornerGap.before)
        let kept = try await provider.cachedGraph(covering: [CornerGap.before])
        try #require(kept?.edges.map(\.highway) == ["residential"])
        database.fail(with: URLError(.notConnectedToInternet))
        let recorder = try await recordCornerGap(over: provider)

        let hike = try await recorder.stop()

        #expect(CornerGap.followsThePath(hike.route), "the stretch follows the path, its first way the download's")
    }

    /// Stop finished the journal and the app ended before the save, so the
    /// next launch's recovery saves it, and can get there before the
    /// downloaded areas have opened: it waits for them, which here is when
    /// the area holding the path comes to be read.
    @Test("A Stop the launch's recovery saves waits for the downloads to open, and bridges the stretch from them")
    func recoveredStopWaitsForTheDownloads() async throws {
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let downloads = StubDownloadedRegions()
        let provider = cornerGapProvider(database: database, downloads: downloads, overpass: GapOverpass())
        let journal = TrackJournal(directory: directory, clock: clock.read)
        try await journal.start(sessionID: UUID(), startedAt: clock.now)
        for (index, end) in [CornerGap.before, CornerGap.after].enumerated() {
            if index > 0 { clock.advance(by: 3600) }
            try await journal.append(RecordingPoint(
                latitude: end.latitude,
                longitude: end.longitude,
                timestamp: clock.now,
                horizontalAccuracy: 8
            ))
        }
        try await journal.finish(at: clock.now)
        let recorder = makeRecorder(
            trailGraphProvider: provider,
            trailGraphNetworkDecision: { _ in .denied("no connection") }
        )
        var waited = false
        recorder.downloadsOpened = { [clock] in
            downloads.install(CornerGap.pathSquare, as: CornerGap.southWestName, at: clock.now)
            waited = true
        }

        await recorder.recoverOpenSession()

        let hike = try #require(try context.fetch(FetchDescriptor<Hike>()).first)
        #expect(waited, "the recovery waited for the downloads")
        #expect(!hike.isRecording)
        #expect(CornerGap.followsThePath(hike.route), "the stretch follows the path the download holds")
    }

    /// Fourteen fixes two hours apart, each a region east of the one before,
    /// so every leg is a lost stretch and the corridor names fourteen
    /// regions: the first four held by a download, the other ten not.
    @Test("Stop spends its download cap on regions no download holds, and reads the held ones off the device")
    func stopSpendsItsCapOnRegionsNoDownloadHolds() async throws {
        let held = 4
        let count = held + TrailGraphCorridor.maximumGapRegions + 2
        let fixes = (0..<count).map { column in
            CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86 + Double(column) * 360 / 4096)
        }
        let regions = fixes.map { TrailGraphRegion(containing: $0, zoom: TrailGraphSquareGrid.regionZoom) }
        try #require(Set(regions).count == count)
        let provider = PartlyDownloadedTrailGraphProvider(holding: Set(regions.prefix(held)))
        let recorder = makeRecorder(trailGraphProvider: provider)
        await recorder.start()
        for (index, coordinate) in fixes.enumerated() {
            if index > 0 { clock.advance(by: 7200) }
            source.deliver(fix(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
        await settleDelegateHop(until: "every fix's region to be refused for want of signal") {
            regions.allSatisfy { region in
                if case .waiting? = recorder.trailGraphPrefetchStates[region] { true } else { false }
            }
        }
        await provider.reconnect()

        _ = try await recorder.stop()

        #expect(await provider.readRegions() == Array(regions.prefix(held)))
        #expect(
            await provider.fetchedRegions()
                == Array(regions.dropFirst(held).prefix(TrailGraphCorridor.maximumGapRegions))
        )
    }

    // MARK: Harness

    private func cornerGapProvider(
        database: StubTrailCellDatabase,
        downloads: StubDownloadedRegions,
        overpass: GapOverpass
    ) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(
            directory: directory.appendingPathComponent("TrailGraphs", isDirectory: true),
            clock: clock.read,
            squares: TrailGraphSquareLibrary(
                database: database,
                downloads: downloads,
                layout: .routing,
                clock: clock.read
            ),
            transport: { _ in try overpass.respond() }
        )
    }

    /// A recording with the network refused across the corner stretch: a fix
    /// in the north-west region, an hour without one, and a fix in the
    /// south-east one, each region refused for want of signal as its fix
    /// arrived, or read from the provider's cache where it keeps it.
    private func recordCornerGap(over provider: OverpassTrailGraphProvider) async throws -> HikeRecorder {
        let recorder = makeRecorder(
            trailGraphProvider: provider,
            trailGraphNetworkDecision: { _ in .denied("no connection") }
        )
        await recorder.start()
        let ends = [CornerGap.northWest, CornerGap.southEast]
        try #require([CornerGap.before, CornerGap.after].compactMap(provider.region(containing:)) == ends)
        source.deliver(fix(latitude: CornerGap.before.latitude, longitude: CornerGap.before.longitude))
        clock.advance(by: 3600)
        source.deliver(fix(latitude: CornerGap.after.latitude, longitude: CornerGap.after.longitude))
        await settleDelegateHop(until: "both fixes' regions to be refused for want of signal, or read") {
            ends.allSatisfy { region in
                switch recorder.trailGraphPrefetchStates[region] {
                case .waiting, .loaded: true
                default: false
                }
            }
        }
        return recorder
    }
}
