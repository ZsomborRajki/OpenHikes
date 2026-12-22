//
//  ElevationGraphTests.swift
//  OpenHikesTests
//
//  What stands where a hike's screen draws its graph: the graph's room while
//  the profile is being built, and the sentence that there are no heights
//  only once a profile says so. A walk's summary asks the same through
//  `WalkSummaryGraphTests`.
//
//  Each way a line can come to nothing is held to an answer, because a screen
//  left pending keeps an empty room for good.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

@MainActor
@Suite("Elevation graph")
struct ElevationGraphTests {
    private struct Refused: Error {}

    private static func route(heights: [Double?]) -> [RouteCoordinate] {
        heights.enumerated().map { index, height in
            RouteCoordinate(latitude: 47 + Double(index) * 0.004, longitude: 12, elevation: height)
        }
    }

    /// What the hike's screen draws for the line `read` holds.
    private static func graph(reading read: SelectedLine.Read) async throws -> ElevationGraph {
        ElevationGraph(try await HikeDetailPreparation.prepare(reading: read).profile)
    }

    private static func isAbsent(_ graph: ElevationGraph) -> Bool {
        if case .absent = graph { true } else { false }
    }

    private static func isDrawn(_ graph: ElevationGraph) -> Bool {
        if case .profile = graph { true } else { false }
    }

    @Test("a profile still to be built is pending")
    func noProfileIsPending() {
        guard case .pending = ElevationGraph(nil) else {
            Issue.record("a profile nobody has built yet says nothing about the heights")
            return
        }
    }

    @Test("a profile with heights is drawn")
    func heightsAreDrawn() {
        #expect(Self.isDrawn(ElevationGraph(RouteProfile(route: Self.route(heights: [600, 700, 650])))))
    }

    @Test(
        "a line with nothing to draw a graph from has none",
        arguments: [[], [600], [nil], [nil, nil, nil], [nil, 600, nil]] as [[Double?]]
    )
    func nothingToDrawIsAbsent(heights: [Double?]) {
        #expect(Self.isAbsent(ElevationGraph(RouteProfile(route: Self.route(heights: heights)))))
    }

    @Test("a hike deleted before its line was read has none")
    func aDeletedHikeIsAbsent() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.replaceRoute(with: Self.route(heights: [600, 700])) }
        try context.save()
        context.delete(hike)
        try context.save()

        #expect(Self.isAbsent(try await Self.graph(reading: SelectedLine().read(of: hike))))
    }

    @Test("a line whose first read failed is drawn once it has been read")
    func aFailedReadIsDrawnOnceRead() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.replaceRoute(with: Self.route(heights: [600, 700])) }
        try context.save()
        let hasFailed = Mutex(false)
        let lines = SelectedLine { context, id in
            let failsNow = hasFailed.withLock { failed in
                defer { failed = true }
                return !failed
            }
            if failsNow { throw Refused() }
            return try SelectedLine.fetchHike(context, id)
        }
        let watch = SelectedLineStoreWatch { lines.refresh() }
        watch.follow(hike, since: .now)
        let shown = ShownLine()

        let failed = shown.show(hike, selection: lines, followedBy: watch)
        #expect(Self.isAbsent(try await Self.graph(reading: failed)))

        // The screen builds its profile again for each revision.
        await settleDelegateHop(until: "the line has been read") { shown.revision == 1 }
        #expect(Self.isDrawn(try await Self.graph(reading: try #require(shown.read))))
    }
}
