//
//  TrailWalkSessionTests+DarkWarning.swift
//  OpenHikesTests
//
//  The after-dark warning is given once a walk, however many launches the walk
//  takes.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension TrailWalkSessionTests {
    /// How the next launch finds the walk the last one warned.
    enum WarnedWalk: CaseIterable, Sendable {
        case following, paused, pausedOvernight, unreadableAtFirst
    }

    /// One launch: a session with reminders of its own, reading only what the
    /// store was given before it. Its dusk is a quarter of an hour away, and
    /// the trail takes over half an hour.
    private struct Launch {
        let session: TrailWalkSession
        let reminders: MovementReminderHarness.Harness
        let dusk: Date

        var posted: [MovementReminderKind] { reminders.notifier.postedKinds }

        /// Whether nothing but a warning already given could keep one back.
        var endsAfterDark: Bool {
            let now = reminders.clock.now
            return now < dusk && session.secondsLeft().map { now.addingTimeInterval($0) > dusk } == true
        }
    }

    private func launch(
        save: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) -> Launch {
        let reminders = MovementReminderHarness.harness(clock: clock)
        let dusk = clock.now.addingTimeInterval(15 * 60)
        let session = TrailWalkSession(
            context: ModelContext(context.container),
            reminders: reminders.controller,
            clock: clock.read,
            daylight: { _, _, _ in WeatherDaylight(civilDusk: dusk) },
            save: save
        )
        return Launch(session: session, reminders: reminders, dusk: dusk)
    }

    /// Starts a walk along `hike` by hand, and walks it to its fourth point.
    private func startLateWalk(_ launch: Launch, along hike: Hike) {
        let profile = RouteProfile(route: hike.route)
        #expect(launch.session.start(hike: hike, profile: profile))
        walk(launch.session, hike: hike, profile: profile, from: 0, through: 3)
    }

    /// A walk the first launch warned about, and the hike as the store has it.
    private func warnedWalk(in launch: Launch) async throws -> UUID {
        let id = hike().id
        try context.save()
        startLateWalk(launch, along: try Fixture.hike(id, in: launch.session.context))
        await launch.reminders.controller.settle()
        #expect(launch.posted == [.afterDark], "precondition: the walk was warned")
        return id
    }

    private func walkOn(_ launch: Launch, along id: UUID) async throws {
        let walked = try Fixture.hike(id, in: launch.session.context)
        walk(launch.session, hike: walked, profile: RouteProfile(route: walked.route), from: 4, through: 6)
        await launch.reminders.controller.settle()
        #expect(launch.session.walkedHikeID == id)
        #expect(launch.endsAfterDark, "the walk still ends after dark")
    }

    @Test("a walk warned about the dark is not warned again by the next launch", arguments: WarnedWalk.allCases)
    func aRelaunchDoesNotWarnAgain(found: WarnedWalk) async throws {
        let first = launch()
        let id = try await warnedWalk(in: first)
        if found == .paused || found == .pausedOvernight { #expect(first.session.pause()) }
        if found == .pausedOvernight { clock.advance(by: 20 * 3600) }

        let next = launch()
        let readable = next.session.fetchLocalStates
        if found == .unreadableAtFirst {
            next.session.fetchLocalStates = { _ in throw CocoaError(.fileReadUnknown) }
        }
        next.session.restoreAtLaunch()
        #expect((next.session.walkedHikeID == nil) == (found == .unreadableAtFirst))
        next.session.fetchLocalStates = readable
        if next.session.phase == .paused { #expect(next.session.resume()) }
        try await walkOn(next, along: id)

        #expect(next.posted.isEmpty)
    }

    @Test("a walk begun after a warned one is warned as well", arguments: [false, true])
    func theNextWalkIsWarned(onAnotherTrail: Bool) async throws {
        let id = try await warnedWalk(in: launch())
        let another = hike(title: "Valley Path").id
        try context.save()

        let next = launch()
        next.session.restoreAtLaunch()
        #expect(next.session.walkedHikeID == id)
        next.session.end()
        startLateWalk(next, along: try Fixture.hike(onAnotherTrail ? another : id, in: next.session.context))
        await next.reminders.controller.settle()

        #expect(next.posted == [.afterDark])
    }

    @Test("a warning the store refused is kept by the next fix")
    func aRefusedWriteIsMadeAgain() async throws {
        var refusing = false
        let first = launch { store in
            if refusing { throw CocoaError(.fileWriteUnknown) }
            try store.save()
        }
        let id = hike().id
        try context.save()
        let walked = try Fixture.hike(id, in: first.session.context)
        startLateWalk(first, along: walked)
        refusing = true
        clock.advance(by: 2)
        await first.reminders.controller.settle()
        #expect(first.posted == [.afterDark])
        #expect(walked.walkInProgress?.warnedOfDarkAt == nil, "precondition: the store refused it")

        refusing = false
        let profile = RouteProfile(route: walked.route)
        first.session.recordForegroundMatch(
            hike: walked,
            profile: profile,
            distance: profile.distances[3],
            at: clock.now.addingTimeInterval(-1)
        )

        let next = launch()
        next.session.restoreAtLaunch()
        try await walkOn(next, along: id)
        #expect(next.posted.isEmpty)
    }

    @Test("a stale walk whose end the store refused is not warned again when it is resumed")
    func aStaleWalkLeftOpenIsNotWarnedAgain() async throws {
        let first = launch()
        let id = try await warnedWalk(in: first)
        #expect(first.session.pause())
        clock.advance(by: TrailWalkPolicy.staleAtLaunchAfter + 60)

        var refusing = true
        let next = launch { store in
            if refusing { throw CocoaError(.fileWriteUnknown) }
            try store.save()
        }
        next.session.restoreAtLaunch()
        refusing = false
        #expect(next.session.resume(), "precondition: the walk was left under way")
        try await walkOn(next, along: id)

        #expect(next.posted.isEmpty)
    }

    @Test("a warning iOS would not show is still owed after a relaunch")
    func aRefusedBannerIsStillOwed() async throws {
        let first = launch()
        first.reminders.notifier.refusesPosts = .max
        let id = hike().id
        try context.save()
        startLateWalk(first, along: try Fixture.hike(id, in: first.session.context))
        await first.reminders.controller.settle()
        #expect(first.posted.isEmpty, "precondition: refused")

        let next = launch()
        next.session.restoreAtLaunch()
        try await walkOn(next, along: id)
        #expect(next.posted == [.afterDark])
    }

    @Test("a warning that lands after its walk has ended is not the next walk's")
    func aLateBannerIsNotTheNextWalks() async throws {
        let only = launch()
        only.reminders.notifier.holdsThePost = true
        let ended = hike().id
        let begun = hike(title: "Valley Path").id
        try context.save()
        startLateWalk(only, along: try Fixture.hike(ended, in: only.session.context))
        guard await only.reminders.notifier.awaitPost() else { return }

        only.session.end()
        let next = try Fixture.hike(begun, in: only.session.context)
        #expect(only.session.start(hike: next, profile: RouteProfile(route: next.route)))
        only.reminders.notifier.answerPost(taken: true)
        await only.reminders.controller.settle()
        #expect(only.session.record?.warnedOfDarkAt == nil)

        try await walkOn(only, along: begun)
        #expect(only.posted == [.afterDark, .afterDark])
    }
}
