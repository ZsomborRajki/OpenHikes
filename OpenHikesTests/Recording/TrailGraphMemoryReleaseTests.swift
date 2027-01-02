//
//  TrailGraphMemoryReleaseTests.swift
//  OpenHikesTests
//
//  What the trail graph's provider lets go of in memory, by how big the
//  regions are and when the system asks, and that a region let go of is never
//  downloaded for it.
//
//  What is in memory is told by taking the directory away: nothing else is
//  left to answer from.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Synchronization
import Testing
import UIKit

/// Overpass, counting what it is asked.
nonisolated private final class CountedRegions: Sendable {
    static let successStatusCode = 200

    private let count = Mutex(0)

    var requests: Int { count.withLock(\.self) }

    func respond() -> OverpassHTTPResponse {
        count.withLock { $0 += 1 }
        return OverpassHTTPResponse(
            data: Data(OverpassGraphFixture.alpineRoute.utf8),
            statusCode: Self.successStatusCode,
            headers: [:]
        )
    }
}

@Suite("Trail graph memory let go of")
struct TrailGraphMemoryReleaseTests {
    /// The regions kept whatever their size, and the files kept, written out
    /// rather than read from the provider.
    private static let newestKept = 4
    private static let maximumFiles = 64

    private let directory = Scratch.path()
    private let overpass = CountedRegions()

    /// A middle of a region of its own for each index. Each region's graph has
    /// one edge.
    nonisolated private static func coordinate(_ index: Int) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: 47.63, longitude: 10.0 + Double(index) * 0.1)
    }

    private func provider(edges: Int = 1000) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(directory: directory, maximumMemoryEdges: edges) { [overpass] _ in
            overpass.respond()
        }
    }

    private func fetch(_ indices: Range<Int>, with provider: OverpassTrailGraphProvider) async throws {
        for index in indices { try await provider.prefetch(around: Self.coordinate(index)) }
    }

    /// Which of `indices` are in memory. The directory is gone afterwards.
    private func inMemory(_ indices: Range<Int>, of provider: OverpassTrailGraphProvider) async throws -> [Int] {
        try FileManager.default.removeItem(at: directory)
        var kept: [Int] = []
        for index in indices where await provider.isKept(around: Self.coordinate(index)) { kept.append(index) }
        return kept
    }

    @Test("regions are let go of once their edges pass the bound, oldest first")
    func edgesAreBounded() async throws {
        let provider = provider(edges: 6)
        try await fetch(0..<10, with: provider)

        #expect(try await inMemory(0..<10, of: provider) == Array(4..<10))
    }

    @Test("the newest regions stay, however many edges they have")
    func newestStay() async throws {
        let provider = provider(edges: 0)
        try await fetch(0..<10, with: provider)

        #expect(try await inMemory(0..<10, of: provider) == Array((10 - Self.newestKept)..<10))
    }

    @Test("a region let go of is read from disk again, never downloaded")
    func comesBackFromDisk() async throws {
        let provider = provider(edges: 0)
        try await fetch(0..<10, with: provider)
        await provider.releaseMemory()

        try await fetch(0..<10, with: provider)
        let graph = try await provider.cachedGraph(covering: (0..<10).map(Self.coordinate))

        #expect(graph?.edges.isEmpty == false)
        #expect(overpass.requests == 10)
    }

    @Test("a memory warning's release keeps nothing but a recording's regions")
    func releaseKeepsTheRecording() async throws {
        let provider = provider()
        try await fetch(0..<8, with: provider)
        provider.holdForRecording(Set([0, 5].compactMap { provider.region(containing: Self.coordinate($0)) }))

        await provider.releaseMemory()

        #expect(try await inMemory(0..<8, of: provider) == [0, 5])
    }

    /// A day's ride can cross dozens, and the phone is in a pocket.
    @Test("of a recording's regions a memory warning leaves the newest few")
    func releaseLeavesTheNewestOfALongRecording() async throws {
        let provider = provider()
        try await fetch(0..<8, with: provider)
        provider.holdForRecording(Set((0..<6).compactMap { provider.region(containing: Self.coordinate($0)) }))

        await provider.releaseMemory()

        #expect(try await inMemory(0..<8, of: provider) == Array((6 - Self.newestKept)..<6))
    }

    @Test("readers that start at once each have the whole line, from disk")
    func readersAtOnce() async throws {
        let provider = provider(edges: 0)
        try await fetch(0..<10, with: provider)
        await provider.releaseMemory()

        let missing = try await withThrowingTaskGroup(of: Int.self) { group in
            for reader in 0..<4 {
                group.addTask {
                    let line = (0..<10).map { Self.coordinate(($0 + reader * 3) % 10) }
                    return try await provider.assembledGraph(covering: line).missingRegions.count
                }
            }
            var missing = 0
            for try await count in group { missing += count }
            return missing
        }

        #expect(missing == 0)
        #expect(overpass.requests == 10)
    }

    @Test("a recording's regions stay past the bound until it ends")
    func recordingStaysPastTheBound() async throws {
        let provider = provider(edges: 0)
        provider.holdForRecording(Set([0, 1].compactMap { provider.region(containing: Self.coordinate($0)) }))
        try await fetch(0..<10, with: provider)
        // Its own, and the newest beside them.
        let kept = Array(0..<2) + Array((10 - Self.newestKept)..<10)
        #expect(try await inMemory(0..<10, of: provider) == kept)

        provider.holdForRecording([])
        try await fetch(10..<12, with: provider)

        #expect(try await inMemory(0..<2, of: provider).isEmpty)
    }

    /// The disk can be full, and the region is then nowhere else.
    @Test("a region the disk has no copy of and will not take stays in memory")
    func unfiledRegionStays() async throws {
        try Data().write(to: directory)
        let provider = provider(edges: 0)
        try await fetch(0..<10, with: provider)

        await provider.releaseMemory()

        try await fetch(0..<10, with: provider)
        #expect(overpass.requests == 10)
    }

    @Test("a region whose file has gone is written again before it is let go of")
    func missingFileIsWrittenAgain() async throws {
        let provider = provider()
        try await fetch(0..<3, with: provider)
        try FileManager.default.removeItem(at: directory)

        await provider.releaseMemory()

        try await fetch(0..<3, with: provider)
        #expect(overpass.requests == 3)
    }

    /// The disk trims its oldest files, and the region walked in all day was
    /// the first one written.
    @Test("a region's file counts as used when the region is let go of")
    func letGoStampsTheFile() async throws {
        let provider = provider()
        try await fetch(0..<Self.maximumFiles, with: provider)
        _ = try await provider.cachedGraph(covering: [Self.coordinate(0)])
        await provider.releaseMemory()

        try await fetch(Self.maximumFiles..<(Self.maximumFiles + 1), with: provider)
        try await fetch(0..<1, with: provider)

        #expect(overpass.requests == Self.maximumFiles + 1)
    }

    @Test("the app has both its trail graphs let go at a memory warning")
    func warningReachesBothProviders() async throws {
        let center = NotificationCenter()
        let (trails, routing) = (ScriptedTrailGraph(.empty), ScriptedTrailGraph(.empty))
        let model = Fixture.appModel(
            in: try Fixture.modelContainer(),
            tiles: TileSandbox(),
            trailGraph: trails,
            routingGraph: routing,
            lifecycleCenter: center
        )

        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        await settleDelegateHop(until: "both trail graphs to be told") {
            trails.releases == 1 && routing.releases == 1
        }
        withExtendedLifetime(model) { /* The observation is the model's. */ }
    }
}
