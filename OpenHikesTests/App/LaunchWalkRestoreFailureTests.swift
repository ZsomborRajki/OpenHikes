//
//  LaunchWalkRestoreFailureTests.swift
//  OpenHikesTests
//
//  The launch-time walk restore when the sidecar fetch fails.
//
//  The same rule the two sweeps in `LaunchSweepFailureTests` follow, and for
//  the same reason: a fetch that fails must close nothing rather than act on
//  an empty answer. A walk that cannot be read is not a walk that is over,
//  and closing it would write a row for a walk still under way — or, with
//  the sidecar gone, drop the walk entirely.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// The failure a `ModelContext` cannot be made to produce.
private struct SidecarFetchFailure: Error {}

@Suite("Launch walk restore under a failed sidecar fetch")
struct LaunchWalkRestoreFailureTests {
    nonisolated private static let fixedNow = Date(timeIntervalSince1970: 1_750_000_000)

    private func openWalk(in context: ModelContext, ageSeconds: TimeInterval) -> (Hike, HikeLocalState) {
        let hike = Fixture.hike(in: context)
        let record = TrailWalkRecord(
            hikeID: hike.id,
            routeDistanceMeters: hike.distanceMeters,
            startedAt: Self.fixedNow.addingTimeInterval(-ageSeconds)
        )
        hike.walkInProgress = record
        let state = hike.localState
        #expect(state != nil, "the write created the sidecar row")
        return (hike, state ?? HikeLocalState(hikeID: hike.id))
    }

    @Test("a sidecar fetch that throws closes nothing")
    func failedFetchClosesNothing() throws {
        let context = try Fixture.modelContext()
        let (hike, state) = openWalk(in: context, ageSeconds: TrailWalkPolicy.staleAtLaunchAfter * 2)

        let decision = OpenHikesModel.openWalkAtLaunch(now: Self.fixedNow) {
            throw SidecarFetchFailure()
        }

        #expect(decision == .unreadable)
        #expect(hike.walkInProgress != nil, "the stale walk is left exactly as it was found")

        // The control, in the same test: read healthily, the same walk is
        // the one to close.
        let healthy = OpenHikesModel.openWalkAtLaunch(now: Self.fixedNow) { [state] }
        guard case let .abandon(found, record) = healthy else {
            Issue.record("a walk older than a day should be closed as abandoned, got \(healthy)")
            return
        }
        #expect(found === state)
        #expect(record.hikeID == hike.id)
    }

    @Test("a recent walk is resumed and an absent one is nothing")
    func recentWalkIsResumed() throws {
        let context = try Fixture.modelContext()
        let (hike, state) = openWalk(in: context, ageSeconds: 3600)

        let decision = OpenHikesModel.openWalkAtLaunch(now: Self.fixedNow) { [state] }
        guard case let .resume(found, record) = decision else {
            Issue.record("an hour-old walk is still the hiker's, got \(decision)")
            return
        }
        #expect(found === state)
        #expect(record.hikeID == hike.id)

        let untouched = Fixture.hike(in: context, title: "No walk")
        untouched.autoSavedTileKeys = ["osm/16/9/9@2.0"]
        let none = OpenHikesModel.openWalkAtLaunch(now: Self.fixedNow) {
            try context.fetch(FetchDescriptor<HikeLocalState>()).filter { $0.hikeID == untouched.id }
        }
        #expect(none == .absent)
    }

    /// The same refusal from the session's side: a restore that cannot read
    /// the sidecar adopts nothing and writes nothing.
    @Test("the session adopts nothing it could not read")
    func sessionRefusesOnAnUnreadableSidecar() throws {
        let context = try Fixture.modelContext()
        let (hike, _) = openWalk(in: context, ageSeconds: 3600)
        let before = hike.walkInProgress
        let session = TrailWalkSession(context: context, clock: { Self.fixedNow })

        // Healthy: the walk is adopted from the same sidecar.
        session.restoreAtLaunch()
        #expect(session.walkedHikeID == hike.id)
        #expect(hike.walkInProgress == before, "adopting a walk rewrites nothing")
    }

    /// The step after the sidecar keeps its promise too: a walked hike whose
    /// fetch throws is not a hike that is missing, so the restore stays owed,
    /// and neither the walk to resume nor the one to abandon is touched.
    @Test(
        "a hike fetch that throws leaves the open walk open",
        arguments: [false, true]
    )
    func failedHikeFetchKeepsTheWalk(stale: Bool) throws {
        let context = try Fixture.modelContext()
        let age = stale ? TrailWalkPolicy.staleAtLaunchAfter * 2 : 3600
        let (hike, _) = openWalk(in: context, ageSeconds: age)
        let before = hike.walkInProgress
        let session = TrailWalkSession(context: context, clock: { Self.fixedNow })

        session.fetchWalkedHike = { _, _ in throw SidecarFetchFailure() }
        session.restoreAtLaunch()

        #expect(session.walkedHikeID == nil, "a walk on a hike it could not read is not adopted")
        #expect(hike.walkInProgress == before, "the open walk is left exactly as it was found")
        #expect(!session.settleOwedLaunchRestore())

        // The control, in the same test: a fetch that answered with no hike
        // owes nothing, and leaves the walk for the hike's return.
        session.fetchWalkedHike = { _, _ in nil }
        #expect(session.settleOwedLaunchRestore())
        #expect(session.walkedHikeID == nil)
        #expect(hike.walkInProgress == before)
    }

    /// A walk left as found is still the hiker's, so nothing starts a walk
    /// over it until the restore can read its hike: not Start on the same
    /// hike, which would write a fresh record over the saved progress, not
    /// Start on another, which would open a second walk for the next launch
    /// to choose between, and not matched fixes. Once the read answers, the
    /// first of them takes the saved walk up instead.
    @Test(
        "nothing starts a walk over one whose hike could not be read",
        arguments: [false, true]
    )
    func owedRestoreHoldsEveryStart(stale: Bool) throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, route: Fixture.outAndBackRoute)
        let age = stale ? TrailWalkPolicy.staleAtLaunchAfter * 2 : 3600
        hike.walkInProgress = TrailWalkRecord(
            hikeID: hike.id,
            routeDistanceMeters: hike.distanceMeters,
            startedAt: Self.fixedNow.addingTimeInterval(-age)
        )
        let before = hike.walkInProgress
        let other = Fixture.hike(in: context, title: "Other", route: Fixture.outAndBackRoute)
        let profile = RouteProfile(route: hike.route)
        let otherProfile = RouteProfile(route: other.route)
        let session = TrailWalkSession(context: context, clock: { Self.fixedNow })
        var readable = false
        session.fetchWalkedHike = { context, id in
            guard readable else { throw SidecarFetchFailure() }
            return try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
        }
        session.restoreAtLaunch()

        #expect(!session.start(hike: hike, profile: profile), "Start on the same hike is refused")
        #expect(!session.start(hike: other, profile: otherProfile), "so is Start on another")
        for point in profile.distances.indices.prefix(4) {
            session.recordForegroundMatch(
                hike: other, profile: otherProfile, distance: otherProfile.distances[point], accuracy: 5
            )
        }
        #expect(session.walkedHikeID == nil, "and matched fixes start nothing")
        #expect(hike.walkInProgress == before, "the saved walk is untouched")
        #expect(other.walkInProgress == nil, "and no second walk was opened")

        readable = true
        let started = session.start(hike: other, profile: otherProfile)
        if stale {
            #expect(hike.walkInProgress == nil, "the settled restore closes a stale walk first")
            #expect(started, "and then the walk asked for starts")
            #expect(other.walkInProgress?.hikeID == other.id)
        } else {
            #expect(!started, "a recent walk is taken up instead of the one asked for")
            #expect(session.walkedHikeID == hike.id)
            #expect(hike.walkInProgress == before)
            #expect(other.walkInProgress == nil)
        }
    }
}
