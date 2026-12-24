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

        session.recordRouteDistance(hikeID: walked.id, offRouteMeters: 400, at: clock.now)
        clock.advance(by: MovementReminderPolicy.offTrailDwell)
        session.recordRouteDistance(hikeID: walked.id, offRouteMeters: 400, at: clock.now)
        await harness.controller.settle()

        #expect(session.offTrailQuestion?.trailTitle == Self.newName)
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

    /// As a rename on the hiker's other device arrives: saved by the mirroring's
    /// own context, and brought into the walked hike by the hikes list's query.
    @Test("a rename another context saves reaches the walk")
    func aRenameSavedElsewhereReachesTheWalk() throws {
        let session = session()
        let walked = startedWalk(session).hike
        let elsewhere = ModelContext(context.container)
        try Fixture.hike(walked.id, in: elsewhere).customName = Self.newName
        try elsewhere.save()

        #expect(try Fixture.hike(walked.id, in: context) === walked)

        #expect(session.walkUnderWayTitle == Self.newName)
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
