//
//  LaunchLocalStateSweepTests.swift
//  OpenHikesTests
//
//  The launch sweep that collects `HikeLocalState` rows whose hike is gone.
//
//  The companion to `LaunchSweepFailureTests`, whose two sweeps collect files;
//  this one collects a row, and it exists because a sidecar is the one thing
//  in the app nothing else can reach. The stores cannot be related, so nothing
//  cascades, and `Hike.deleteLocalState()` — the only thing that removes one —
//  runs on the local deletion path alone. A hike deleted on the hiker's other
//  device arrives as a mirrored row deletion that cannot touch this store.
//
//  The rule is the one both file sweeps follow: a `Hike` fetch that came back
//  empty because it *failed* makes every sidecar on the device an orphan, and a
//  sidecar is where this device's whole record of the tiles it has lives. So the
//  fetch is a closure, for the reason spelled out in the other file — nothing
//  makes a `ModelContext` throw on demand, and without the seam the `guard`
//  could be rewritten as `?? []` with every test still green.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// The failure a `ModelContext` cannot be made to produce.
private struct StoreFetchFailure: Error {}

@Suite("Launch orphaned local state sweep")
struct LaunchLocalStateSweepTests {
    /// What a red run means, in the terms the user would meet it.
    private static let emptyClaimComment: Comment = """
        The failed fetch swept with an empty hike list. In the app that ends in deleting every \
        device-local sidecar there is — every hike's record of the map it downloaded for a \
        valley with no signal, and the walk it has under way.
        """

    /// A live hike with a sidecar, and an orphaned sidecar beside it: the row
    /// left behind when a hike goes without `deleteLocalState()`, which is
    /// every way a hike can go except the swipe in `MapSheet`.
    private struct Fixtures {
        let context: ModelContext
        let wait: UnclaimedWait
        let live: Hike
        let orphanedHikeID: UUID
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
        return Fixtures(
            context: context,
            wait: try .scratch(),
            live: live,
            orphanedHikeID: doomedID
        )
    }

    private func sidecars(in context: ModelContext) -> [HikeLocalState] {
        (try? context.fetch(FetchDescriptor<HikeLocalState>())) ?? []
    }

    /// The sweep as the app runs it, with both fetches and the deletion going
    /// to the same context the instance method hands them.
    @discardableResult private func sweep(
        _ context: ModelContext,
        after wait: UnclaimedWait,
        at launch: Date,
        fetchingHikes fetchHikes: (() throws -> [Hike])? = nil
    ) -> [HikeLocalState] {
        OpenHikesModel.reclaimOrphanedLocalStates(
            after: wait,
            now: launch,
            fetchingHikes: fetchHikes ?? { try context.fetch(FetchDescriptor<Hike>()) },
            fetchingLocalStates: { try context.fetch(FetchDescriptor<HikeLocalState>()) },
            deleting: { orphans in
                for orphan in orphans { context.delete(orphan) }
                try context.save()
            }
        )
    }

    /// Every launch but the one at which the orphan's wait is over.
    ///
    /// - Returns: That last launch.
    private func sweepUntilTheLastLaunch(_ fixtures: Fixtures) throws -> Date {
        let launches = UnclaimedWait.launchesUntilOver()
        for launch in launches.dropLast() {
            #expect(sweep(fixtures.context, after: fixtures.wait, at: launch).isEmpty)
        }
        #expect(sidecars(in: fixtures.context).count == 2, "nothing goes before the wait is over")
        return try #require(launches.last)
    }

    @Test("the orphaned sidecar goes in time and a live hike's is left alone")
    func sweepsTheOrphanOnly() throws {
        let fixtures = try fixtures()
        let last = try sweepUntilTheLastLaunch(fixtures)

        let swept = sweep(fixtures.context, after: fixtures.wait, at: last)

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
        let last = try sweepUntilTheLastLaunch(fixtures)

        let swept = sweep(fixtures.context, after: fixtures.wait, at: last) { throw StoreFetchFailure() }

        #expect(swept.isEmpty, Self.emptyClaimComment)
        #expect(sidecars(in: fixtures.context).count == 2, Self.emptyClaimComment)

        // The control, in the same test: read healthily, the orphan was
        // sweepable all along.
        #expect(sweep(fixtures.context, after: fixtures.wait, at: last).count == 1)
        #expect(sidecars(in: fixtures.context).count == 1)
    }

    @Test("a sidecar fetch that throws sweeps nothing")
    func failedSidecarFetchSweepsNothing() throws {
        let fixtures = try fixtures()
        let last = try sweepUntilTheLastLaunch(fixtures)

        let swept = OpenHikesModel.reclaimOrphanedLocalStates(
            after: fixtures.wait,
            now: last,
            fetchingHikes: { try fixtures.context.fetch(FetchDescriptor<Hike>()) },
            fetchingLocalStates: { throw StoreFetchFailure() },
            deleting: { _ in
                Issue.record("a sidecar fetch that failed must not reach a deletion")
            }
        )

        #expect(swept.isEmpty)
        #expect(sidecars(in: fixtures.context).count == 2)
    }

    /// A commit the store refuses leaves the row for the next launch rather
    /// than reporting it gone — the same answer a refused deletion gives in
    /// `HikeDeletion`.
    @Test("a deletion the store refuses is reported as nothing swept, and tried again")
    func refusedDeletionSweepsNothing() throws {
        let fixtures = try fixtures()
        let last = try sweepUntilTheLastLaunch(fixtures)
        var asked = 0

        let swept = OpenHikesModel.reclaimOrphanedLocalStates(
            after: fixtures.wait,
            now: last,
            fetchingHikes: { try fixtures.context.fetch(FetchDescriptor<Hike>()) },
            fetchingLocalStates: { try fixtures.context.fetch(FetchDescriptor<HikeLocalState>()) },
            deleting: { orphans in
                asked = orphans.count
                throw StoreFetchFailure()
            }
        )

        #expect(asked == 1)
        #expect(swept.isEmpty)
        #expect(sidecars(in: fixtures.context).count == 2)
        #expect(sweep(fixtures.context, after: fixtures.wait, at: last).count == 1)
    }

    /// Signing out of iCloud takes every hike off the device and none of the
    /// sidecars, and signing in again brings the hikes back.
    @Test("a library that comes back empty for a while keeps what its hikes had here")
    func emptiedLibraryKeepsItsSidecars() throws {
        let fixtures = try fixtures()
        let launches = UnclaimedWait.launchesUntilOver()

        for launch in launches.dropLast() {
            #expect(sweep(fixtures.context, after: fixtures.wait, at: launch) { [] }.isEmpty)
        }
        let last = try #require(launches.last)
        let swept = sweep(fixtures.context, after: fixtures.wait, at: last)

        #expect(swept.map(\.hikeID) == [fixtures.orphanedHikeID])
        #expect(fixtures.live.autoSavedTileKeys == ["osm/14/8723/5685@2.0"])
    }

    /// Every sidecar there is belongs to a hike that is gone.
    @Test("a library that stays empty gives up every sidecar once the wait is over")
    func emptyLibrarySweepsEverything() throws {
        let fixtures = try fixtures()
        let last = try sweepUntilTheLastLaunch(fixtures)
        fixtures.context.delete(fixtures.live)
        try fixtures.context.save()

        #expect(sweep(fixtures.context, after: fixtures.wait, at: last).count == 1)
        for launch in UnclaimedWait.launchesUntilOver(from: last) {
            sweep(fixtures.context, after: fixtures.wait, at: launch)
        }
        #expect(sidecars(in: fixtures.context).isEmpty)
    }
}
