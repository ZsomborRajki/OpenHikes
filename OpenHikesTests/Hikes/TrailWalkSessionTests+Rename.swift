//
//  TrailWalkSessionTests+Rename.swift
//  OpenHikesTests
//
//  A trail renamed during its walk goes by its new name wherever the app
//  talks about the walk.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension TrailWalkSessionTests {
    private static let newName = "Sunday Loop"
    /// Comfortably past ``MovementReminderPolicy/offTrailMeters``.
    private static let wellOff = 400.0

    private func remindingSession(
        _ harness: MovementReminderHarness.Harness,
        dusk: Date? = nil
    ) -> TrailWalkSession {
        TrailWalkSession(
            context: context,
            reminders: harness.controller,
            clock: clock.read,
            daylight: { _, _, _ in WeatherDaylight(civilDusk: dusk) }
        )
    }

    /// A walk started by hand, so that no fix has said anything under the old
    /// name.
    private func startedWalk(_ session: TrailWalkSession) -> (hike: Hike, profile: RouteProfile) {
        let walked = hike()
        let profile = RouteProfile(route: walked.route)
        #expect(session.start(hike: walked, profile: profile))
        return (walked, profile)
    }

    /// Two fixes well off the route, the dwell apart.
    private func leaveTheTrail(_ session: TrailWalkSession, hike: Hike) {
        session.recordRouteDistance(hikeID: hike.id, offRouteMeters: Self.wellOff, at: clock.now)
        clock.advance(by: MovementReminderPolicy.offTrailDwell)
        session.recordRouteDistance(hikeID: hike.id, offRouteMeters: Self.wellOff, at: clock.now)
    }

    /// As the hiker's other device sends one: saved by a context of the
    /// mirroring's own.
    private func renameElsewhere(_ hike: Hike) throws {
        let elsewhere = ModelContext(context.container)
        try Fixture.hike(hike.id, in: elsewhere).customName = Self.newName
        try elsewhere.save()
    }

    private func banner(
        _ kind: MovementReminderKind,
        from harness: MovementReminderHarness.Harness
    ) throws -> MovementReminder {
        try #require(harness.notifier.posted.first { $0.kind == kind })
    }

    /// The record button, the note on every other trail and Siri's refusal
    /// name the walk through these two.
    @Test("the walk goes by its trail's new name, and by its own again once that is cleared")
    func aRenameReachesWhatNamesTheWalk() {
        let session = session()
        let walked = startedWalk(session).hike
        #expect(session.walkUnderWayTitle == "Ridge Loop")

        walked.customName = Self.newName
        #expect(session.walkedHikeTitle == Self.newName)
        #expect(session.walkUnderWayTitle == Self.newName)

        walked.customName = nil
        #expect(session.walkUnderWayTitle == "Ridge Loop")
    }

    @Test("leaving a renamed trail asks and warns about it by its new name")
    func aRenameReachesTheOffTrailQuestion() async throws {
        let harness = MovementReminderHarness.harness(clock: clock)
        let session = remindingSession(harness)
        let (walked, profile) = startedWalk(session)
        walk(session, hike: walked, profile: profile, from: 0, through: 6)
        walked.customName = Self.newName

        leaveTheTrail(session, hike: walked)
        await harness.controller.settle()

        #expect(session.offTrailQuestion?.trailTitle == Self.newName)
        #expect(try banner(.leftTheTrail, from: harness).body.contains(Self.newName))
    }

    @Test("a warning iOS would not show before the rename goes by the new name when it is shown after it")
    func aRenameReachesAWarningHeldBack() async throws {
        let harness = MovementReminderHarness.harness(clock: clock)
        harness.notifier.isAuthorized = false
        let session = remindingSession(harness)
        let (walked, profile) = startedWalk(session)
        walk(session, hike: walked, profile: profile, from: 0, through: 6)
        leaveTheTrail(session, hike: walked)
        await harness.controller.settle()
        #expect(harness.notifier.posted.isEmpty, "precondition: refused")

        walked.customName = Self.newName
        harness.notifier.isAuthorized = true
        harness.postDidBecomeActive()
        await harness.controller.settle()

        #expect(try banner(.leftTheTrail, from: harness).body.contains(Self.newName))
    }

    @Test("a renamed trail is warned about by its new name when its walk will end after dark")
    func aRenameReachesTheDarkWarning() async throws {
        let harness = MovementReminderHarness.harness(clock: clock)
        // Eight minutes of light, and the trail takes over half an hour.
        let session = remindingSession(harness, dusk: clock.now.addingTimeInterval(8 * 60))
        let (walked, profile) = startedWalk(session)
        walked.customName = Self.newName

        walk(session, hike: walked, profile: profile, from: 0, through: 4)
        await harness.controller.settle()

        #expect(try banner(.afterDark, from: harness).body.contains(Self.newName))
    }

    @Test("a trail renamed while its walk is paused goes by its new name in the reminder to resume")
    func aRenameDuringThePauseReachesItsReminder() async throws {
        let harness = MovementReminderHarness.harness(clock: clock)
        let session = remindingSession(harness)
        let (walked, profile) = startedWalk(session)
        walk(session, hike: walked, profile: profile, from: 0, through: 2)
        #expect(session.pause())
        walked.customName = Self.newName

        walk(session, hike: walked, profile: profile, from: 3, through: 19)
        await harness.controller.settle()

        #expect(try banner(.resumeWalk, from: harness).body.contains(Self.newName))
    }

    @Test("a rename sent by another device reaches the walk with the hikes list's query")
    func aRenameSavedElsewhereReachesTheWalk() throws {
        let session = session()
        let walked = startedWalk(session).hike
        try renameElsewhere(walked)

        #expect(try Fixture.hike(walked.id, in: context) === walked, "what the query does with every save")

        #expect(session.walkUnderWayTitle == Self.newName)
    }

    @Test("a rename sent by another device reaches the question and the banner with no list to query for it")
    func aRenameSavedElsewhereReachesAPocket() async throws {
        let harness = MovementReminderHarness.harness(clock: clock)
        let session = remindingSession(harness)
        let (walked, profile) = startedWalk(session)
        walk(session, hike: walked, profile: profile, from: 0, through: 6)
        try renameElsewhere(walked)

        leaveTheTrail(session, hike: walked)
        await harness.controller.settle()

        #expect(session.offTrailQuestion?.trailTitle == Self.newName)
        #expect(try banner(.leftTheTrail, from: harness).body.contains(Self.newName))
    }

    @Test("a hike without a name is not asked about with a blank")
    func aHikeWithoutANameIsCalledAHike() {
        let session = session()
        let walked = hike(title: "") { $0.customName = Self.newName }
        #expect(session.start(hike: walked, profile: RouteProfile(route: walked.route)))
        #expect(session.walkUnderWayTitle == Self.newName)

        walked.customName = nil

        #expect(session.walkUnderWayTitle == "Hike")
    }

    /// The walk outlives its hike until a fix or an End closes it, and nothing
    /// records beside it meanwhile, so the question has to go on naming it.
    @Test("a renamed trail deleted during its walk is still named, until the walk ends")
    func aDeletedHikeIsNamedUntilItsWalkEnds() throws {
        let session = session()
        let walked = startedWalk(session).hike
        walked.customName = Self.newName
        try context.save()

        context.delete(walked)
        #expect(session.walkUnderWayTitle == Self.newName)
        try context.save()
        #expect(!walked.isAttached, "precondition: the save has detached it")
        #expect(session.walkUnderWayTitle == Self.newName)

        session.end()
        #expect(session.walkUnderWayTitle == nil)
        #expect(session.walkedHikeTitle.isEmpty)
    }
}
