//
//  HikeListSortTests.swift
//  OpenHikesTests
//
//  The orders a library can be put in, and what a missing figure does.
//
//  Real `Hike` rows in an in-memory container, for the reason
//  ``HikeListOrderTests`` gives: the elevation figures live in the unmirrored
//  sidecar, and a stand-in would test the passthrough away.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

// swiftlint:disable no_magic_numbers

@Suite("The orders a library can be put in")
struct HikeListSortTests {
    @Test("longest first is by distance, not by date")
    func longestFirst() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)

        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil, sort: .longest)

        #expect(arranged.map(\.title) == ["Long", "Middling", "Short"])
    }

    @Test("by name is case- and accent-blind, so É files under E, and numbers sort by value")
    func alphabetical() throws {
        let context = try Fixture.modelContext()
        let hikes = [
            Fixture.hike(in: context, title: "zebra trail") { $0.date = .now },
            Fixture.hike(in: context, title: "Walk, Track 10") { $0.date = .now },
            Fixture.hike(in: context, title: "Écrins Loop") { $0.date = .now },
            Fixture.hike(in: context, title: "Walk, Track 2") { $0.date = .now },
            Fixture.hike(in: context, title: "Alpine Way") { $0.date = .now },
        ]

        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil, sort: .alphabetical)

        // Écrins between Alpine and zebra: a hiker looking for it under E is
        // not helped by it sorting after Z, which a plain `<` would do. And
        // Track 2 before Track 10, which a plain `<` would put the other way.
        #expect(arranged.map(\.title) == [
            "Alpine Way", "Écrins Loop", "Walk, Track 2", "Walk, Track 10", "zebra trail",
        ])
    }

    @Test("names that differ only in leading zeros tie, and fall back to the newest")
    func leadingZerosTieByDate() throws {
        let context = try Fixture.modelContext()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let hikes = [
            Fixture.hike(in: context, title: "Track 2") { $0.date = start },
            Fixture.hike(in: context, title: "Track 02") { $0.date = start.addingTimeInterval(60) },
        ]

        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil, sort: .alphabetical)

        #expect(arranged.map(\.title) == ["Track 02", "Track 2"])
    }

    @Test("a hike nothing has measured sorts last rather than as flat")
    func missingElevationSortsLast() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        let climbed = try #require(hikes.first { $0.title == "Short" })
        climbed.climbMeters = 900
        climbed.descentMeters = 900

        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil, sort: .hilliest)

        // Zero would be a claim — a flat walk — and "not worked out yet" is
        // not one, so the measured hike leads and the rest keep date order.
        #expect(arranged.first?.title == "Short")
        // The unmeasured two keep the order underneath every sort, which is
        // newest first — Middling was walked today, Long yesterday.
        #expect(arranged.dropFirst().map(\.title) == ["Middling", "Long"])
    }

    @Test("half a measurement sorts with the unmeasured, not as a smaller figure")
    func halfMeasuredSortsLast() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        let measured = try #require(hikes.first { $0.title == "Long" })
        measured.climbMeters = 100
        measured.descentMeters = 100
        // Climbed but not yet descended: an unfinished figure, which would
        // otherwise sort wherever its measured half happened to land.
        let half = try #require(hikes.first { $0.title == "Short" })
        half.climbMeters = 5000

        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil, sort: .hilliest)

        #expect(arranged.map(\.title) == ["Long", "Middling", "Short"])
    }

    @Test("only Hilliest asks for elevation figures to be validated", arguments: HikeListSort.allCases)
    func onlyHilliestNeedsValidation(sort: HikeListSort) async throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)

        let validated = try await Self.validated(hikes, under: sort)

        #expect(validated == (sort == .hilliest ? [hikes.map(\.id)] : []))
    }

    @Test("a non-nil figure still needs its route identity validated")
    func measuredHikesAreValidated() async throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        for hike in hikes {
            hike.climbMeters = 100
            hike.descentMeters = 100
        }

        #expect(try await Self.validated(hikes, under: .hilliest) == [hikes.map(\.id)])
    }

    @Test("an empty library has nothing to validate")
    func anEmptyListIsNotValidated() async throws {
        #expect(try await Self.validated([], under: .hilliest).isEmpty)
    }

    @Test("a hand-made order outranks whatever sort is chosen")
    func draggingWinsOverTheSort() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        let byLength = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil, sort: .longest)

        HikeListOrder.move(byLength, from: IndexSet(integer: 2), to: 0)

        // The sort is still `.longest`, and the hiker's order is what draws:
        // picking a sort is how the drag is given up, not something that
        // happens behind them.
        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil, sort: .longest)
        #expect(arranged.map(\.title) == ["Short", "Long", "Middling"])
    }

    /// The hikes the list's task hands each measurement under `sort`. The
    /// first cancels the task, which would otherwise wait for the next save.
    private static func validated(_ hikes: [Hike], under sort: HikeListSort) async throws -> [[UUID]] {
        let container = try hikes.first?.modelContext?.container ?? Fixture.modelContainer()
        let first = FirstMeasurement()
        let observing = Task {
            await HikeListMetrics.observeElevation(
                in: hikes,
                sortedBy: sort,
                container: container,
                measuring: first.measure
            ) { Issue.record("nothing was measured to publish") }
        }
        await observing.value
        return first.asked
    }

    /// Three hikes whose length and date disagree, so an order that claims to
    /// be by length cannot pass by accident.
    private func makeHikes(in context: ModelContext) throws -> [Hike] {
        let day = TimeInterval(60 * 60 * 24)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let rows: [(String, Double, Int)] = [
            ("Short", 2000, 2),
            ("Middling", 8000, 0),
            ("Long", 20_000, 1),
        ]
        let hikes = rows.map { title, distance, daysOld in
            Fixture.hike(in: context, title: title) { hike in
                hike.distanceMeters = distance
                hike.date = start.addingTimeInterval(-Double(daysOld) * day)
            }
        }
        try context.save()
        return hikes
    }
}

/// Notes the hikes it is asked to measure, measures none, and ends the task
/// that asked.
nonisolated private final class FirstMeasurement: Sendable {
    private let log = Mutex<[[UUID]]>([])

    var asked: [[UUID]] { log.withLock { $0 } }

    @concurrent
    func measure(_ hikeIDs: [UUID], in _: ModelContainer) async -> HikeListMetrics.ElevationMeasurements {
        log.withLock { $0.append(hikeIDs) }
        withUnsafeCurrentTask { $0?.cancel() }
        return HikeListMetrics.ElevationMeasurements()
    }
}

// swiftlint:enable no_magic_numbers
