//
//  LaunchLocalStateSweepTests.swift
//  OpenHikesTests
//
//  The sweep of the `HikeLocalState` rows whose hike is gone. A hike fetch that
//  failed must sweep nothing, nor may a library with no hike in it: either
//  would make every row on the device an orphan.
//  `OpenHikesModel+LaunchSweeps.swift` says why the rows are left behind, and
//  why the sweep is handed its fetches. When it runs is `LocalStateSweepRunTests`'
//  subject.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// The failure a `ModelContext` cannot be made to produce.
private struct StoreFetchFailure: Error {}

@MainActor
@Suite("Launch orphaned local state sweep")
struct LaunchLocalStateSweepTests {
    /// What a red run means, in the terms the user would meet it.
    private static let emptyClaimComment: Comment = """
        The failed fetch swept with an empty hike list. In the app this deletes every device-local \
        sidecar there is — every hike's record of the map it downloaded for a valley \
        with no signal, and the walk it has under way.
        """

    /// A live hike with a sidecar, and an orphaned one beside it: the row a
    /// deletion on another device leaves behind.
    private struct Fixtures {
        let context: ModelContext
        let live: Hike
        let orphanedHikeID: UUID
        /// The orphan's, over at the next sweep.
        let wait: UnclaimedWait
    }

    private func fixtures() throws -> Fixtures {
        let context = try Fixture.modelContext()
        let live = Fixture.hike(in: context, title: "Still in the library")
        live.autoSavedTileKeys = ["osm/14/8723/5685@2.0"]
        let doomed = Fixture.hike(in: context, title: "Deleted on the other phone")
        doomed.autoSavedTileKeys = ["osm/14/8724/5685@2.0"]
        let doomedID = doomed.id
        // The mirrored deletion, as this store sees it: the row goes and the
        // sidecar is not so much as looked at.
        context.delete(doomed)
        try context.save()
        try #require(
            sidecars(in: context).count == 2,
            "the deleted hike's sidecar is what this suite is about"
        )
        let wait = try UnclaimedWait.scratch()
        wait.passAlmost(for: doomedID)
        return Fixtures(context: context, live: live, orphanedHikeID: doomedID, wait: wait)
    }

    private func sidecars(in context: ModelContext) -> [HikeLocalState] {
        (try? context.fetch(FetchDescriptor<HikeLocalState>())) ?? []
    }

    @Test("the orphaned sidecar goes and a live hike's is left alone")
    func sweepsTheOrphanOnly() throws {
        let fixtures = try fixtures()

        let swept = OpenHikesModel.reclaimOrphanedLocalStates(in: fixtures.context, waiting: fixtures.wait)

        #expect(swept.count == 1)
        #expect(swept.first?.hikeID == fixtures.orphanedHikeID)
        let left = sidecars(in: fixtures.context)
        #expect(left.count == 1)
        #expect(left.first?.hikeID == fixtures.live.id)
        #expect(
            fixtures.live.autoSavedTileKeys == ["osm/14/8723/5685@2.0"],
            "and the surviving hike still knows what it has on disk"
        )
    }

    @Test("a hike fetch that throws sweeps nothing, not even the orphan")
    func failedHikeFetchSweepsNothing() throws {
        let fixtures = try fixtures()

        let swept = OpenHikesModel.reclaimOrphanedLocalStates(
            in: fixtures.context,
            waiting: fixtures.wait,
            fetchingHikes: { _ in throw StoreFetchFailure() }
        )

        #expect(swept.isEmpty, Self.emptyClaimComment)
        #expect(sidecars(in: fixtures.context).count == 2, Self.emptyClaimComment)

        // The control, in the same test: read healthily, the orphan was
        // sweepable all along.
        #expect(OpenHikesModel.reclaimOrphanedLocalStates(in: fixtures.context, waiting: fixtures.wait).count == 1)
        #expect(sidecars(in: fixtures.context).count == 1)
    }

    @Test("a sidecar fetch that throws sweeps nothing")
    func failedSidecarFetchSweepsNothing() throws {
        let fixtures = try fixtures()

        let swept = OpenHikesModel.reclaimOrphanedLocalStates(
            in: fixtures.context,
            waiting: fixtures.wait,
            fetchingLocalStates: { _ in throw StoreFetchFailure() },
            save: { _ in Issue.record("a sidecar fetch that failed must not reach a deletion") }
        )

        #expect(swept.isEmpty)
        #expect(sidecars(in: fixtures.context).count == 2)
    }

    /// The context is the app's shared one, whose next save would otherwise
    /// delete the row, by when the hike may be back. What the hiker had pending
    /// there is not the sweep's to lose.
    @Test("a deletion the store refuses is not left for the next save, and takes no edit with it")
    func refusedDeletionSweepsNothing() throws {
        let fixtures = try fixtures()
        fixtures.live.customName = "Renamed"
        var saves = 0

        let swept = OpenHikesModel.reclaimOrphanedLocalStates(
            in: fixtures.context,
            waiting: fixtures.wait,
            save: { context in
                saves += 1
                guard saves == 1 else { throw StoreFetchFailure() }
                try context.save()
            }
        )
        try #require(saves == 2, "the hiker's edit, then the deletion")
        try fixtures.context.save()

        #expect(swept.isEmpty)
        #expect(sidecars(in: fixtures.context).count == 2)
        #expect(fixtures.live.customName == "Renamed")
    }

    /// A hike whose row is kept may come back, and would have lost its workout.
    @Test("only a deletion the store took has the workout removed from Health")
    func refusedDeletionKeepsTheWorkout() async throws {
        let fixtures = try fixtures()
        let orphan = try HikeLocalState.forHike(fixtures.orphanedHikeID, in: fixtures.context)
        orphan.wroteToHealth = true
        try fixtures.context.save()
        let workouts = StubWorkoutWriter()

        let refused = OpenHikesModel.reclaimOrphanedLocalStates(
            in: fixtures.context,
            waiting: fixtures.wait,
            workouts: workouts,
            save: { _ in throw StoreFetchFailure() }
        )
        try #require(refused.isEmpty)

        // The sweep that goes through is the barrier: a request from the
        // refused one would be there ahead of its own.
        fixtures.wait.passAlmost(for: fixtures.orphanedHikeID)
        let swept = OpenHikesModel.reclaimOrphanedLocalStates(
            in: fixtures.context,
            waiting: fixtures.wait,
            workouts: workouts
        )
        try #require(swept.count == 1)
        await settleDelegateHop(until: "Health to be asked for the swept hike's workout") {
            !workouts.deleted.isEmpty
        }
        #expect(workouts.deleted == [fixtures.orphanedHikeID])
    }

    /// What signing out of iCloud leaves, and what a launch after signing in
    /// again begins with.
    @Test("a library with no hike in it sweeps nothing")
    func emptyLibrarySweepsNothing() throws {
        let fixtures = try fixtures()
        fixtures.context.delete(fixtures.live)
        try fixtures.context.save()

        #expect(OpenHikesModel.reclaimOrphanedLocalStates(in: fixtures.context, waiting: fixtures.wait).isEmpty)
        #expect(sidecars(in: fixtures.context).count == 2)
    }
}
