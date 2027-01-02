//
//  RouteEditStepsTests+Clock.swift
//  OpenHikesTests
//
//  What steps leave of the recording's own walk: a pause a straightened
//  stretch draws over still leaves its time out, and the time a removed
//  stretch takes off is the same whether its step was saved before a step
//  that clears the line's clock or with it.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension RouteEditStepsTests {
    /// The recording's own walk along `hike`'s line, `activeSeconds` of it
    /// walked.
    func recordedWalk(of hike: Hike, activeSeconds: TimeInterval, in context: ModelContext) throws -> HikeWalk {
        let walk = Fixture.walk(
            of: hike,
            from: Line.start,
            seconds: activeSeconds,
            covering: hike.distanceMeters,
            endReason: .recorded,
            alongItsLine: true
        )
        walk.endedAt = try #require(hike.route.last { $0.timestamp != nil }?.timestamp)
        try context.save()
        return walk
    }

    /// How much longer than a minute the gap before the sixth point is.
    private static let pauseSeconds: TimeInterval = 600

    /// Eleven points a minute apart, but for an eleven-minute pause before
    /// the sixth: nine minutes walked.
    static let pausedRoute: [RouteCoordinate] = (0...10).map { index in
        var walked = point(index)
        if index >= 5 { walked.timestamp = walked.timestamp?.addingTimeInterval(pauseSeconds) }
        if index == 5 { walked.boundary = .paused }
        return walked
    }

    @Test("a stretch straightened across a pause leaves the walk the time it was walked")
    func straightenedAcrossAPause() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, route: Self.pausedRoute)
        let walked = RouteTrim.recordedSeconds(of: Self.pausedRoute)
        #expect(walked == 9 * Line.secondsPerPoint, "precondition: the pause is not walking")
        let walk = try recordedWalk(of: hike, activeSeconds: walked, in: context)
        let distances = RouteTrim.distances(along: Self.pausedRoute)
        let session = await visit(hike, in: context)

        await session.beginStretch()
        session.move(.start, to: distances[3])
        session.move(.end, to: distances[7])
        await session.straightenStretch()
        #expect(await session.save(to: destination(for: hike, in: context)))

        #expect(walk.activeSeconds == walked)
        let paused = hike.route.contains(where: \.isPauseBoundary)
        #expect(paused, "the pause is still on the line")
    }

    @Test("a stretch removed comes off the walk's time once, whether saved before the line was turned round or with it")
    func removedThenTurned() async throws {
        let context = try Fixture.modelContext()
        let removed = Line.walkSeconds - 3 * Line.secondsPerPoint

        let together = try savedHike(in: context)
        let walkedTogether = try recordedWalk(of: together, activeSeconds: Line.walkSeconds, in: context)
        let both = await visit(together, in: context)
        await removeTheMiddle(in: both)
        await both.reverse()
        #expect(await both.save(to: destination(for: together, in: context)))
        #expect(walkedTogether.activeSeconds == removed)

        let apart = try savedHike(in: context)
        let walkedApart = try recordedWalk(of: apart, activeSeconds: Line.walkSeconds, in: context)
        let first = await visit(apart, in: context)
        await removeTheMiddle(in: first)
        #expect(await first.save(to: destination(for: apart, in: context)))
        let second = await visit(apart, in: context)
        await second.reverse()
        #expect(await second.save(to: destination(for: apart, in: context)))
        #expect(walkedApart.activeSeconds == removed)

        // Both taken back on a later visit: the time comes back once.
        let again = await visit(together, in: context)
        await again.undo()
        await again.undo()
        #expect(again.steps.isEmpty)
        #expect(await again.save(to: destination(for: together, in: context)))
        #expect(walkedTogether.activeSeconds == Line.walkSeconds)
    }

    /// A walk whose Start and Stop were pressed either side of its fixes.
    private func pressedWalk(of hike: Hike, in context: ModelContext) throws -> HikeWalk {
        let walk = try recordedWalk(of: hike, activeSeconds: Line.walkSeconds, in: context)
        walk.startedAt = Self.pressedStart
        walk.endedAt = Self.pressedStop
        hike.date = Self.pressedStart
        try context.save()
        return walk
    }

    private static let pressedStart = Line.start.addingTimeInterval(-30)
    private static let pressedStop = Line.start.addingTimeInterval(Line.walkSeconds + 90)

    @Test("an end cut off in the save that closes the loop or doubles the line back ends the walk at the cut")
    func cutThenClosed() async throws {
        let context = try Fixture.modelContext()
        let changes: [(RouteTrimSession) async -> Void] = [{ await $0.closeLoop() }, { await $0.goOutAndBack() }]
        for change in changes {
            let hike = try savedHike(in: context)
            let walk = try pressedWalk(of: hike, in: context)
            let session = await visit(hike, in: context)
            session.move(.end, to: Self.distances[8])
            await change(session)
            #expect(session.steps.count == 2, "precondition: the cut, then the way home")

            #expect(await session.save(to: destination(for: hike, in: context)))

            #expect(walk.endedAt == Self.route[8].timestamp)
            #expect(walk.startedAt == Self.pressedStart, "nothing was cut there")
            #expect(hike.date == Self.pressedStart)
        }
    }

    @Test("a start cut off in the save that turns the line round begins the walk there, and undone gives the day back")
    func cutThenTurned() async throws {
        let context = try Fixture.modelContext()
        let hike = try savedHike(in: context)
        let walk = try pressedWalk(of: hike, in: context)
        let first = await visit(hike, in: context)
        first.move(.start, to: Self.distances[2])
        await first.reverse()
        #expect(await first.save(to: destination(for: hike, in: context)))

        #expect(hike.date == Self.route[2].timestamp)
        #expect(walk.startedAt == Self.route[2].timestamp)
        #expect(walk.endedAt == Self.pressedStop)

        let second = await visit(hike, in: context)
        await second.undo()
        second.move(.start, to: 0)
        await second.reverse()
        #expect(second.steps == [.reverse], "precondition: no cut is left")
        #expect(await second.save(to: destination(for: hike, in: context)))

        #expect(hike.date == Self.pressedStart)
        #expect(walk.startedAt == Self.pressedStart)
        #expect(walk.endedAt == Self.pressedStop)
        #expect(walk.activeSeconds == Line.walkSeconds)
    }

    @Test("a start cut saved on its own, then taken out as the line is turned round, gives the day back")
    func uncutAndTurned() async throws {
        let context = try Fixture.modelContext()
        let hike = try savedHike(in: context)
        let walk = try pressedWalk(of: hike, in: context)
        let first = await visit(hike, in: context)
        first.move(.start, to: Self.distances[2])
        #expect(await first.save(to: destination(for: hike, in: context)))
        #expect(hike.date == Self.route[2].timestamp, "precondition")

        let second = await visit(hike, in: context)
        second.move(.start, to: 0)
        await second.reverse()
        #expect(await second.save(to: destination(for: hike, in: context)))

        #expect(hike.date == Self.pressedStart)
        #expect(walk.startedAt == Self.pressedStart)
        #expect(walk.endedAt == Self.pressedStop)
    }

    @Test("a line only turned round, closed or doubled back keeps the times Start and Stop were pressed")
    func nothingCut() async throws {
        let context = try Fixture.modelContext()
        let changes: [(RouteTrimSession) async -> Void] = [
            { await $0.reverse() }, { await $0.closeLoop() }, { await $0.goOutAndBack() },
        ]
        for change in changes {
            let hike = try savedHike(in: context)
            let walk = try pressedWalk(of: hike, in: context)
            let session = await visit(hike, in: context)
            await change(session)

            #expect(await session.save(to: destination(for: hike, in: context)))

            #expect(hike.date == Self.pressedStart)
            #expect(walk.startedAt == Self.pressedStart)
            #expect(walk.endedAt == Self.pressedStop)
        }
    }

    /// A way home, then the stretch over the turn straightened.
    private func straightenTheTurn(
        in session: RouteTrimSession,
        after wayHome: (RouteTrimSession) async -> Void
    ) async {
        await wayHome(session)
        await session.beginStretch()
        session.move(.start, to: Self.distances[8])
        session.move(.end, to: Self.distances[10] + Self.distances[2])
        await session.straightenStretch()
        #expect(session.steps.count == 2, "precondition")
    }

    @Test("a stretch redrawn over the walk's last fix leaves the walk its times, its minutes and its workout")
    func redrawnOverTheLastFix() async throws {
        let context = try Fixture.modelContext()
        let waysHome: [(RouteTrimSession) async -> Void] = [{ await $0.closeLoop() }, { await $0.goOutAndBack() }]
        for wayHome in waysHome {
            let hike = try savedHike(in: context)
            let walk = try pressedWalk(of: hike, in: context)
            let session = await visit(hike, in: context)
            await straightenTheTurn(in: session, after: wayHome)
            let edited = try #require(await session.editedLine())
            #expect(edited.workoutRoute.last { $0.timestamp != nil }?.timestamp == Self.route[10].timestamp)
            #expect(RouteTrim.recordedSeconds(of: edited.workoutRoute) == Line.walkSeconds)

            #expect(await session.save(to: destination(for: hike, in: context)))

            #expect(hike.date == Self.pressedStart)
            #expect(walk.startedAt == Self.pressedStart)
            #expect(walk.endedAt == Self.pressedStop)
            #expect(walk.activeSeconds == Line.walkSeconds)
        }
    }

    @Test("minutes cut off, undone and put back after the last fix was redrawn come off and back once")
    func editedAgainAfterTheLastFixWasRedrawn() async throws {
        let context = try Fixture.modelContext()
        let hike = try savedHike(in: context)
        let walk = try pressedWalk(of: hike, in: context)
        let first = await visit(hike, in: context)
        await straightenTheTurn(in: first) { await $0.goOutAndBack() }
        #expect(await first.save(to: destination(for: hike, in: context)))

        let second = await visit(hike, in: context)
        second.move(.end, to: Self.distances[6])
        #expect(await second.save(to: destination(for: hike, in: context)))
        #expect(walk.activeSeconds == 6 * Line.secondsPerPoint)
        #expect(walk.endedAt == Self.route[6].timestamp)

        let third = await visit(hike, in: context)
        third.move(.end, to: third.totalMeters)
        await third.undo()
        #expect(third.steps == [.outAndBack], "precondition")
        #expect(await third.save(to: destination(for: hike, in: context)))
        #expect(walk.activeSeconds == Line.walkSeconds)
        #expect(walk.endedAt == Self.pressedStop)

        #expect(await visit(hike, in: context).revert(in: destination(for: hike, in: context)))
        #expect(hike.route == Self.route)
        #expect(walk.activeSeconds == Line.walkSeconds)
    }

    @Test("a walk an earlier build took the turn's minutes off has them back at its next save")
    func minutesAnEarlierBuildTookOff() async throws {
        let context = try Fixture.modelContext()
        let hike = try savedHike(in: context)
        let walk = try pressedWalk(of: hike, in: context)
        let first = await visit(hike, in: context)
        await straightenTheTurn(in: first) { await $0.goOutAndBack() }
        #expect(await first.save(to: destination(for: hike, in: context)))
        // As 1.8.1 wrote it: no time past the point the stretch begins at.
        hike.replaceRoute(with: hike.route.filter { point in
            point.timestamp.map { $0 <= Self.route[8].timestamp ?? .distantPast } ?? true
        })
        var edit = try #require(hike.routeEdit)
        edit.lineRevision = TrailWalkRecord.routeRevision(of: hike.route)
        hike.routeEdit = edit
        walk.activeSeconds = 8 * Line.secondsPerPoint
        try context.save()

        let next = await visit(hike, in: context)
        #expect(!next.hasChanges)
        #expect(walk.activeSeconds == 8 * Line.secondsPerPoint)
        await next.reverse()
        #expect(await next.save(to: destination(for: hike, in: context)))

        #expect(walk.activeSeconds == Line.walkSeconds)
    }

    /// What a 1.8.1 build saved of an end cut and *Back to Start* in one
    /// visit: the walk's end stayed where Stop was pressed.
    private func cutAndClosedByAnEarlierBuild(in context: ModelContext) throws -> (hike: Hike, walk: HikeWalk) {
        var home = Self.route[0]
        home.timestamp = nil
        home.provenance = .inferred
        let drawn = Array(Self.route[0...8]) + [home]
        let hike = Fixture.hike(in: context, route: drawn)
        let walk = try recordedWalk(of: hike, activeSeconds: 8 * Line.secondsPerPoint, in: context)
        walk.startedAt = Self.pressedStart
        walk.endedAt = Self.pressedStop
        hike.date = Self.pressedStart
        hike.originalRoute = Self.route
        var original = RouteEdit.Original(distanceMeters: Self.distances[10], date: Self.pressedStart)
        original.recordedWalk = RouteEdit.RecordedWalk(walk)
        original.recordedWalk?.activeSeconds = Line.walkSeconds
        var edit = RouteEdit(original: original)
        edit.routeSteps = [.trim(0...Self.distances[8], endPauses: []), .closeLoop(.straight)]
        edit.lineRevision = TrailWalkRecord.routeRevision(of: drawn)
        hike.routeEdit = edit
        try context.save()
        return (hike, walk)
    }

    @Test("a cut a 1.8.1 build saved with the loop opens on the same line, and moves the times at the next save alone")
    func anEarlierBuildsCutAndLoop() async throws {
        let context = try Fixture.modelContext()
        let (hike, walk) = try cutAndClosedByAnEarlierBuild(in: context)
        let record = hike.routeEditData

        let session = await visit(hike, in: context)

        #expect(session.line?.route == hike.route)
        #expect(!session.hasChanges)
        #expect(!session.drawsKeptLine)
        #expect(await !session.save(to: destination(for: hike, in: context)), "there is nothing to save")
        #expect(walk.endedAt == Self.pressedStop)
        #expect(hike.date == Self.pressedStart)
        #expect(hike.routeEditData == record)

        await session.reverse()
        #expect(await session.save(to: destination(for: hike, in: context)))

        #expect(walk.endedAt == Self.route[8].timestamp)
        #expect(walk.startedAt == Self.pressedStart)
        #expect(hike.date == Self.pressedStart)
        #expect(walk.activeSeconds == 8 * Line.secondsPerPoint)

        #expect(await visit(hike, in: context).revert(in: destination(for: hike, in: context)))
        #expect(hike.route == Self.route)
        #expect(walk.endedAt == Self.pressedStop)
        #expect(walk.activeSeconds == Line.walkSeconds)
    }

    private func removeTheMiddle(in session: RouteTrimSession) async {
        await session.beginStretch()
        session.move(.start, to: Self.distances[3])
        session.move(.end, to: Self.distances[6])
        await session.takeOutStretch()
    }
}
