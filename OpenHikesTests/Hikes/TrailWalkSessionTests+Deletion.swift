//
//  TrailWalkSessionTests+Deletion.swift
//  OpenHikesTests
//
//  What happens to a walk when its hike goes away.
//
//  Split from `TrailWalkSessionTests` the way `+Ends` was, and for the same
//  reason: that suite had reached its length, and these ask a question of
//  their own. A walk hangs off a hike, and there are exactly two ways the
//  hike can stop being there — the swipe in `MapSheet`, which says so, and
//  every other way, which does not. A deletion mirrored from the hiker's
//  other device removes the row and calls nothing; the recorder's own
//  deletions go through `HikeDeletion` and call nothing either. So the walk
//  has to notice on its own, in the session while it is running and at the
//  next launch in the sidecar column it left behind.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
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

    /// The swipe in `MapSheet` is the one deletion that says so. A hike
    /// deleted on the hiker's other device arrives as a mirrored row
    /// deletion and calls nothing, so the walk is noticed on the next fix —
    /// without which no trail can start one, on any screen, until the app is
    /// relaunched.
    @Test("a hike that goes away underneath the walk is noticed on the next fix")
    func vanishedHikeIsNoticedOnTheNextFix() throws {
        let session = session()
        let walked = hike()
        let other = hike(title: "Still in the library")
        walk(session, hike: walked, profile: RouteProfile(route: walked.route), from: 0, through: 5)
        #expect(session.walkedHikeID == walked.id)

        // No `deleteLocalState()`, no `discardWalk`: the row and nothing else,
        // which is all a mirrored deletion can do to this store.
        context.delete(walked)
        try context.save()

        let profile = RouteProfile(route: other.route)
        startWalk(session, hike: other, profile: profile)

        #expect(try walks(of: walked).isEmpty, "a walk with no hike left to hang off keeps no row")
        #expect(session.walkedHikeID == other.id, "and the trail that is still here can be walked")
    }

    /// Signing out of iCloud takes a hike off the device as a deletion
    /// elsewhere does, and signing in again brings it back. Until then its open
    /// walk, the newest there is, must not keep the one really under way from
    /// being adopted.
    @Test("a walk left open on a hike that is missing is passed over, and waits for it")
    func openWalkOfAMissingHikeWaitsForIt() throws {
        // The genuine walk first, so the other is the newer of the two.
        let stillWalked = hike(title: "Walked today")
        let liveProfile = RouteProfile(route: stillWalked.route)
        walk(session(), hike: stillWalked, profile: liveProfile, from: 0, through: 5)

        clock.advance(by: 3600)
        let missing = hike()
        let (missingID, route) = (missing.id, missing.route)
        walk(session(), hike: missing, profile: RouteProfile(route: route), from: 0, through: 5)
        let open = try #require(missing.walkInProgress)
        // The row and nothing else: `deleteLocalState()` is on the local
        // deletion path, which a mirrored deletion never reaches.
        context.delete(missing)
        try context.save()

        let relaunched = session()
        relaunched.restoreAtLaunch()

        #expect(relaunched.walkedHikeID == stillWalked.id)
        let sidecar = try #require(try HikeLocalState.fetchExisting(for: missingID, in: context))
        #expect(sidecar.walkInProgress == open, "and the other walk is left as it was")

        context.insert(Hike(title: "Back again", distanceMeters: 1000, id: missingID, route: route))
        try context.save()
        let after = session()
        after.restoreAtLaunch()
        #expect(after.walkedHikeID == missingID)
    }
}
