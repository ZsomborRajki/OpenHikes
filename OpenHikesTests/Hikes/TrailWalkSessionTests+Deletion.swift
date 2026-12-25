//
//  TrailWalkSessionTests+Deletion.swift
//  OpenHikesTests
//
//  What happens to a walk when its hike goes away. Deleted here, *Delete Hike*
//  tells the session. Deleted on the hiker's other device, or taken away by a
//  sign-out of iCloud, nothing does: the walk has to find out while it runs,
//  and the next launch from the sidecar column it left behind. Which of the two
//  it was cannot be told, so that column is kept for a hike that comes back.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import SwiftUI
import Testing

extension TrailWalkSessionTests {
    @Test("deleting the walked hike forgets the walk without a row")
    func deletedHikeDiscardsTheWalk() throws {
        let session = session()
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        walk(session, hike: hike, profile: profile, from: 0, through: 5)

        session.discardWalk(forDeletedHike: hike.id)

        #expect(session.walkedHikeID == nil)
        #expect(try walks(of: hike).isEmpty)
    }

    /// As iCloud's import deletes one: by a context of its own, off the main
    /// actor.
    private func deleteElsewhere(_ hike: Hike) async throws {
        try await SelectedLineStoreWatchTests.saveElsewhere(hike.id, in: context.container) { stored in
            stored.modelContext?.delete(stored)
        }
    }

    /// As the store has it: a write the walk's own context has yet to commit
    /// is not seen.
    private func storedWalkInProgress(of hikeID: UUID) throws -> TrailWalkRecord? {
        try HikeLocalState.fetchExisting(for: hikeID, in: ModelContext(context.container))?.walkInProgress
    }

    @Test("a hike deleted on another device ends its walk, with no fix to notice it by")
    func aHikeDeletedElsewhereEndsItsWalk() async throws {
        let session = session()
        let walked = hike()
        let other = hike(title: "Still in the library")
        walk(session, hike: walked, profile: RouteProfile(route: walked.route), from: 0, through: 5)
        #expect(try storedWalkInProgress(of: walked.id) != nil)

        try await deleteElsewhere(walked)
        #expect(walked.isAttached, "the walk's own hike is not told")
        await settleDelegateHop(until: "the walk has ended") { session.walkedHikeID == nil }

        #expect(try walks(of: walked).isEmpty, "a walk with no hike left to hang off keeps no row")
        #expect(try storedWalkInProgress(of: walked.id) != nil, "but its sidecar does, for a hike that comes back")
        startWalk(session, hike: other, profile: RouteProfile(route: other.route))
        #expect(session.walkedHikeID == other.id, "the trail that is still here can be walked")
    }

    @Test("so does a stale walk a launch could not close")
    func aHikeDeletedElsewhereEndsAWalkLeftStale() async throws {
        let walked = hike()
        walked.walkInProgress = TrailWalkRecord(
            hikeID: walked.id,
            routeDistanceMeters: walked.distanceMeters,
            startedAt: clock.now
        )
        try context.save()
        clock.advance(by: TrailWalkPolicy.staleAtLaunchAfter + 60)
        let session = TrailWalkSession(
            context: context,
            clock: clock.read,
            save: { _ in throw CocoaError(.fileWriteUnknown) }
        )
        session.restoreAtLaunch()
        try #require(session.walkedHikeID == walked.id)

        try await deleteElsewhere(walked)
        await settleDelegateHop(until: "the walk has ended") { session.walkedHikeID == nil }
    }

    /// The deleted hike's screen can still be up, matching fixes and offering
    /// Start.
    @Test("a hike found deleted is not walked again, by a fix or by hand")
    func aHikeFoundGoneIsNotWalkedAgain() async throws {
        let session = session()
        let walked = hike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 5)
        try await deleteElsewhere(walked)
        await settleDelegateHop(until: "the walk has ended") { session.walkedHikeID == nil }

        // What lets a trail be walked again after an End.
        session.recordOffRoute(hikeID: walked.id)
        #expect(session.hasEndedWalk(hikeID: walked.id), "no plain follow takes the walk's place")
        startWalk(session, hike: walked, profile: profile)
        #expect(session.walkedHikeID == nil)
        #expect(!session.canStartByHand(walked))
        #expect(!session.start(hike: walked, profile: profile))
    }

    /// A walk whose hike is gone with no look having found it out: none that
    /// was made could be answered, and no later save is heard.
    private func walkMissingItsHike(_ session: TrailWalkSession) async throws -> Hike {
        session.hikeWatch.fetch = { _, _ in throw CocoaError(.fileReadUnknown) }
        let walked = hike()
        walk(session, hike: walked, profile: RouteProfile(route: walked.route), from: 0, through: 5)
        try await deleteElsewhere(walked)
        await session.discardWalkIfHikeGone()
        #expect(session.walkedHikeID == walked.id, "a look that fails leaves the walk alone")
        session.hikeWatch.saves = nil
        session.hikeWatch.fetch = SelectedLine.fetchHike
        return walked
    }

    @Test("a look at the walked line that finds none ends the walk of a deleted hike")
    func aLookAtTheLineEndsTheWalkOfADeletedHike() async throws {
        let session = session()
        _ = try await walkMissingItsHike(session)

        session.checkWalkedLine()
        await session.lineCheck?.value

        #expect(session.walkedHikeID == nil)
    }

    @Test("an End says it kept nothing of a deleted hike's walk")
    func anEndKeepsNothingOfADeletedHikesWalk() async throws {
        let session = session()
        let walked = try await walkMissingItsHike(session)

        guard case .discarded = session.end() else {
            Issue.record("the store holds no walk to have kept")
            return
        }
        #expect(session.walkedHikeID == nil)
        #expect(session.lastEndedWalk == nil)
        #expect(try storedWalkInProgress(of: walked.id) != nil, "the hike can come back")
    }

    @Test("another trail's screen does not go on naming the walk of a deleted hike")
    func anotherTrailsScreenAsksForTheWalkedHike() async throws {
        let session = session()
        _ = try await walkMissingItsHike(session)
        let other = hike(title: "Still in the library")

        let window = try HostedWindow(WalkControls(hike: other, session: session) { _ in /* nowhere to go */ })
        defer { window.dismiss() }
        await window.settle(until: "the walk has ended") { session.walkedHikeID == nil }

        #expect(session.canStartByHand(other))
    }

    // MARK: Missing at a launch, and back

    /// A walk along `hike` that an earlier launch left open.
    private func leaveOpenWalk(on hike: Hike) throws -> TrailWalkRecord {
        walk(session(), hike: hike, profile: RouteProfile(route: hike.route), from: 0, through: 5)
        return try #require(hike.walkInProgress)
    }

    /// The session of a launch that found no hike for the walk left open.
    private func launchWithoutTheHike() -> TrailWalkSession {
        let session = session()
        session.fetchWalkedHike = { _, _ in nil }
        session.restoreAtLaunch()
        #expect(session.walkedHikeID == nil, "there is no hike to adopt the walk on")
        #expect(!session.owesLaunchRestore, "and nothing left to try again")
        return session
    }

    /// Start, or the matched fixes that start a walk by themselves.
    private func begin(_ session: TrailWalkSession, on hike: Hike, byHand: Bool) {
        let profile = RouteProfile(route: hike.route)
        if byHand {
            session.start(hike: hike, profile: profile)
        } else {
            startWalk(session, hike: hike, profile: profile, at: 5)
        }
    }

    /// Chosen as the newest open walk, it would keep the one that is really
    /// under way from ever being adopted.
    @Test("a walk left open on a missing hike is passed over and kept, at every launch")
    func aMissingHikesWalkIsPassedOver() throws {
        // The genuine walk first, so that the other is the newer of the two.
        let stillWalked = hike(title: "Walked today")
        _ = try leaveOpenWalk(on: stillWalked)
        clock.advance(by: 3600)
        let missing = hike()
        let missingID = missing.id
        let left = try leaveOpenWalk(on: missing)
        // The row and nothing else, because a mirrored deletion never reaches
        // `deleteLocalState()`.
        context.delete(missing)
        try context.save()

        for _ in 1...2 {
            let relaunched = session()
            relaunched.restoreAtLaunch()

            #expect(relaunched.walkedHikeID == stillWalked.id)
            let kept = try #require(try storedWalkInProgress(of: missingID))
            #expect(kept.startedAt == left.startedAt)
            #expect(kept.coveredFraction.isApproximatelyEqual(to: left.coveredFraction, absoluteTolerance: 1e-8))
            #expect(kept.phase == .paused)
        }
    }

    @Test("a start on a hike that is back takes up the walk it was left with", arguments: [true, false])
    func aStartTakesUpTheWalkLeftOpen(byHand: Bool) throws {
        let hike = hike()
        let left = try leaveOpenWalk(on: hike)
        clock.advance(by: 3600)
        let session = launchWithoutTheHike()

        begin(session, on: hike, byHand: byHand)

        #expect(session.walkedHikeID == hike.id)
        let previous = left.activeSeconds(at: left.lastActivityAt)
        #expect(session.activeSeconds().isApproximatelyEqual(to: previous, absoluteTolerance: 0.01))
        #expect(session.record?.startedAt == left.startedAt, "not a new walk")
        #expect(try #require(session.record).coveredFraction >= left.coveredFraction)
        #expect(try storedWalkInProgress(of: hike.id)?.startedAt == left.startedAt, "nor one written over it")
    }

    /// A launch closes the older of these itself, and the other at the first
    /// look at the app after it.
    @Test(
        "a start on a hike that is back closes a walk left too long, and begins its own",
        arguments: [TrailWalkPolicy.staleAtLaunchAfter, TrailWalkPolicy.abandonAfter], [true, false]
    )
    func aStartClosesAWalkLeftTooLong(bound: TimeInterval, byHand: Bool) throws {
        let hike = hike()
        let left = try leaveOpenWalk(on: hike)
        clock.advance(by: bound + 60)
        let session = launchWithoutTheHike()

        begin(session, on: hike, byHand: byHand)

        #expect(session.record?.startedAt == clock.now)
        #expect(hike.walkInProgress?.startedAt == clock.now)
        let closed = try walks(of: hike)
        #expect(closed.map(\.endReason) == [.abandoned], "what it covered is kept")
        #expect(closed.first?.startedAt == left.startedAt)
    }

    @Test("a hike that is back in the same launch has its walk taken up")
    func aHikeBackInTheSameLaunch() async throws {
        let session = session()
        let walked = hike()
        let id = walked.id
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 5)
        let left = try #require(try storedWalkInProgress(of: id))
        try await deleteElsewhere(walked)
        await settleDelegateHop(until: "the walk has ended") { session.walkedHikeID == nil }
        let back = Hike(
            title: "Ridge Loop",
            distanceMeters: profile.totalDistanceMeters,
            id: id,
            route: Fixture.outAndBackRoute
        )
        context.insert(back)
        try context.save()

        session.start(hike: back, profile: profile)

        #expect(session.record?.startedAt == left.startedAt)
        let resumed = try #require(session.record)
        #expect(resumed.coveredFraction.isApproximatelyEqual(to: left.coveredFraction, absoluteTolerance: 1e-8))
        #expect(session.phase == .following)
        #expect(!session.hasEndedWalk(hikeID: id), "its fixes are the walk's again")
    }

    @Test("a walk kept for its hike holds back no other trail's")
    func aKeptWalkHoldsBackNoOtherTrail() throws {
        let hike = hike()
        let left = try leaveOpenWalk(on: hike)
        clock.advance(by: 3600)
        let session = launchWithoutTheHike()
        let kept = try #require(hike.walkInProgress)
        #expect(kept.startedAt == left.startedAt)
        let other = self.hike(title: "Other")

        #expect(session.start(hike: other, profile: RouteProfile(route: other.route)))

        #expect(session.walkedHikeID == other.id)
        #expect(hike.walkInProgress == kept)
        let relaunched = self.session()
        relaunched.restoreAtLaunch()
        #expect(relaunched.walkedHikeID == other.id, "the newer of the two, with both hikes here")
        #expect(hike.walkInProgress == kept)
    }

    @Test("setting aside a walk keeps the last match and retries a refused save")
    func refusedLastMatch() throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        var refusing = false
        let session = TrailWalkSession(context: context, clock: clock.read, save: { context in
            if refusing { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        try #require(session.start(hike: hike, profile: profile))
        for distance in [0.0, 95, 105] {
            clock.advance(by: 1)
            session.recordForegroundMatch(hike: hike, profile: profile, distance: distance)
        }
        let latest = try #require(session.record)
        try #require(hike.walkInProgress?.lastMatchedAt != latest.lastMatchedAt)
        refusing = true
        session.discardWalk(forDeletedHike: hike.id)
        #expect(session.record == latest)
        refusing = false
        session.discardWalk(forDeletedHike: hike.id)
        #expect(session.record == nil)
        let saved = try #require(try storedWalkInProgress(of: hike.id))
        #expect(saved.lastMatchedAt == latest.lastMatchedAt)
        #expect(saved.coverage.meetsMinimum)
    }

    @Test("a second local row holds the walk through pause and end")
    func duplicateRows() throws {
        let hike = hike()
        let first = try HikeLocalState.forHike(hike.id, in: context)
        let second = HikeLocalState(hikeID: hike.id)
        context.insert(second)
        let start = clock.now.addingTimeInterval(-60)
        second.walkInProgress = TrailWalkRecord(
            hikeID: hike.id, routeDistanceMeters: hike.distanceMeters, startedAt: start
        )
        try context.save()
        let session = session()
        begin(session, on: hike, byHand: true)
        #expect(session.record?.startedAt == start)
        #expect(session.pause())
        #expect(first.walkInProgress == nil)
        #expect(second.walkInProgress?.phase == .paused)
        session.end()
        #expect(second.walkInProgress == nil)
    }

    @Test("a start is refused while there is no reading whether a walk was left open")
    func anUnreadSidecarRefusesAStart() {
        let session = session()
        let hike = hike()
        let profile = RouteProfile(route: hike.route)

        HikeLocalState.$lookupFault.withValue(.init(CocoaError(.fileReadUnknown))) {
            #expect(!session.start(hike: hike, profile: profile))
        }
        #expect(session.walkedHikeID == nil)
        #expect(session.start(hike: hike, profile: profile))
    }
}
