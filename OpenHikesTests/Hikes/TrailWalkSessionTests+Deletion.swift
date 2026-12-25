//
//  TrailWalkSessionTests+Deletion.swift
//  OpenHikesTests
//
//  What happens to a walk when its hike goes away. Deleted here, *Delete Hike*
//  tells the session. Deleted on the hiker's other device, nothing does: the
//  walk has to find out while it runs, and the next launch from the sidecar
//  column it left behind.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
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
        #expect(try storedWalkInProgress(of: walked.id) == nil, "and no launch finds it open")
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
        #expect(try storedWalkInProgress(of: walked.id) == nil)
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

    /// Left set, the column would be chosen at every launch, as the newest open
    /// walk, and the one that is really under way never adopted.
    @Test("a walk left open on a hike that is gone is cleared, not adopted")
    func orphanedOpenWalkIsClearedAtLaunch() throws {
        // The genuine walk first, so that the orphan is the newer of the two.
        let stillWalked = hike(title: "Walked today")
        let liveProfile = RouteProfile(route: stillWalked.route)
        walk(session(), hike: stillWalked, profile: liveProfile, from: 0, through: 5)

        clock.advance(by: 3600)
        let orphaned = hike()
        let orphanedID = orphaned.id
        walk(session(), hike: orphaned, profile: RouteProfile(route: orphaned.route), from: 0, through: 5)
        // The row and nothing else, because a mirrored deletion never reaches
        // `deleteLocalState()`.
        context.delete(orphaned)
        try context.save()

        let relaunched = session()
        relaunched.restoreAtLaunch()

        #expect(relaunched.walkedHikeID == nil, "there is no hike to adopt the newest walk on")
        let sidecar = try #require(
            try context.fetch(FetchDescriptor<HikeLocalState>())
                .first { $0.hikeID == orphanedID }
        )
        #expect(sidecar.walkInProgress == nil, "and the column it left behind is cleared")

        // The launch after, with the orphan out of the way.
        let after = session()
        after.restoreAtLaunch()
        #expect(after.walkedHikeID == stillWalked.id)
    }
}
