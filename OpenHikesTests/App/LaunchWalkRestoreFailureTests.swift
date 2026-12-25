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

    /// Which of a restore's two reads throws.
    enum Unreadable: CaseIterable, Sendable {
        case hike, sidecar
    }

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

    /// The same refusal from the session's side, asked once the next launch,
    /// whose read answers, has found the walk where this one left it.
    @Test("the session adopts nothing it could not read, and writes nothing")
    func sessionRefusesOnAnUnreadableSidecar() async throws {
        let context = try Fixture.modelContext()
        let (hike, _) = openWalk(in: context, ageSeconds: 3600)
        try context.save()
        let before = hike.walkInProgress
        var saves = 0
        let session = TrailWalkSession(context: context, clock: { Self.fixedNow }, save: { context in
            saves += 1
            try context.save()
        })
        session.fetchLocalStates = { _ in throw SidecarFetchFailure() }

        session.restoreAtLaunch()
        let nextLaunch = TrailWalkSession(context: ModelContext(context.container), clock: { Self.fixedNow })
        nextLaunch.restoreAtLaunch()
        await nextLaunch.lineCheck?.value

        #expect(nextLaunch.walkedHikeID == hike.id, "the walk is still there to be read")
        #expect(nextLaunch.record?.startedAt == before?.startedAt)
        #expect(session.walkedHikeID == nil)
        #expect(hike.walkInProgress == before, "the open walk is left exactly as it was found")
        #expect(saves == 0)
        #expect(!context.hasChanges)
    }

    /// Asked of the saves too: the same record written again is a write no
    /// comparison sees.
    @Test("adopting a walk rewrites nothing")
    func adoptionRewritesNothing() async throws {
        let context = try Fixture.modelContext()
        let (hike, _) = openWalk(in: context, ageSeconds: 3600)
        try context.save()
        let before = hike.walkInProgress
        var saves = 0
        let session = TrailWalkSession(context: context, clock: { Self.fixedNow }, save: { _ in saves += 1 })

        session.restoreAtLaunch()
        await session.lineCheck?.value

        #expect(session.walkedHikeID == hike.id)
        #expect(hike.walkInProgress == before)
        #expect(saves == 0)
        #expect(!context.hasChanges)
    }

    @Test("the next fix takes up the walk once its record can be read", arguments: [false, true])
    func nextFixTakesUpTheWalk(inBackground: Bool) throws {
        let context = try Fixture.modelContext()
        let (hike, _) = openWalk(in: context, ageSeconds: 3600)
        let profile = RouteProfile(route: hike.route)
        var walk = try #require(hike.walkInProgress)
        walk.coverage.record(distance: profile.distances[0])
        walk.coverage.record(distance: profile.distances[2])
        hike.walkInProgress = walk
        let session = TrailWalkSession(context: context, clock: { Self.fixedNow })
        let readable = session.fetchLocalStates
        session.fetchLocalStates = { _ in throw SidecarFetchFailure() }
        session.restoreAtLaunch()
        #expect(session.walkedHikeID == nil, "precondition: the read failed")

        session.fetchLocalStates = readable
        if inBackground {
            session.recordBackgroundMatch(hike: hike, distance: profile.distances[3], at: Self.fixedNow)
        } else {
            session.recordForegroundMatch(hike: hike, profile: profile, distance: profile.distances[3])
        }

        walk.coverage.record(distance: profile.distances[3])
        #expect(session.walkedHikeID == hike.id)
        #expect(session.record?.startedAt == walk.startedAt, "the saved walk, and not a new one")
        #expect(session.record?.coverage == walk.coverage, "which the fix has carried on")
    }

    /// The step after the sidecar keeps its promise too: a walked hike whose
    /// fetch throws is not a hike that is missing, so the walk to resume and the
    /// one to abandon are both still owed.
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
        #expect(session.owesLaunchRestore)

        // The control, in the same test: a fetch that answered with no hike.
        session.fetchWalkedHike = { _, _ in nil }
        session.restoreAtLaunch()
        #expect(session.walkedHikeID == nil)
        #expect(hike.walkInProgress?.startedAt == before?.startedAt)
        if stale {
            #expect(hike.walkInProgress == before)
        } else {
            #expect(hike.walkInProgress?.phase == .paused)
        }
        #expect(!session.owesLaunchRestore, "so it holds back no other start")
    }

    /// A walk left as found is still the hiker's, so nothing starts a walk
    /// over it until the restore can read both it and its hike: not Start on
    /// the same hike, which would write a fresh record over the saved
    /// progress, not Start on another, which would open a second walk for the
    /// next launch to choose between, and not matched fixes. Once the read
    /// answers, the first of them takes the saved walk up instead.
    @Test(
        "nothing starts a walk over one that could not be read",
        arguments: [false, true], Unreadable.allCases
    )
    func owedRestoreHoldsEveryStart(stale: Bool, unreadable: Unreadable) throws {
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
        let readable = (sidecar: session.fetchLocalStates, hike: session.fetchWalkedHike)
        switch unreadable {
        case .hike: session.fetchWalkedHike = { _, _ in throw SidecarFetchFailure() }
        case .sidecar: session.fetchLocalStates = { _ in throw SidecarFetchFailure() }
        }
        session.restoreAtLaunch()

        for (trail, line) in [(hike, profile), (other, otherProfile)] {
            #expect(!session.start(hike: trail, profile: line), "Start is refused on either hike")
            for distance in line.distances.prefix(4) {
                session.recordForegroundMatch(hike: trail, profile: line, distance: distance, accuracy: 5)
            }
        }
        #expect(session.walkedHikeID == nil, "and matched fixes start nothing")
        #expect(hike.walkInProgress == before, "the saved walk is untouched")
        #expect(other.walkInProgress == nil, "and no second walk was opened")

        session.fetchLocalStates = readable.sidecar
        session.fetchWalkedHike = readable.hike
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
