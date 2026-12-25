//
//  RouteEditStepsTests+Undo.swift
//  OpenHikesTests
//
//  *Undo* takes back the newest change, one a tap: what the handles cut since
//  the last step, then the step. What it leaves is what a save writes.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension RouteEditStepsTests {
    /// About 14 km on.
    private static let drivenPoints = 140

    /// The line, then the first fix after a drive home with the recording
    /// paused: a pause standing on the line's own end.
    private static let drivenHome: [RouteCoordinate] = {
        var home = point(drivenPoints)
        home.boundary = .paused
        return route + [home]
    }()

    private func expectUncut(_ session: RouteTrimSession, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(session.trim == nil, sourceLocation: sourceLocation)
        #expect(session.startMeters == 0, sourceLocation: sourceLocation)
        #expect(session.endMeters == session.totalMeters, sourceLocation: sourceLocation)
        #expect(session.pausesTakenOff.isEmpty, sourceLocation: sourceLocation)
    }

    @Test("the cuts made since the last step go first, then the step, and the cuts it was made on come back")
    func oneChangeATap() async throws {
        let context = try Fixture.modelContext()
        let hike = try savedHike(in: context)
        let session = await visit(hike, in: context)
        session.move(.end, to: Self.distances[8])
        await session.reverse()
        let turned = session.steps
        let turnedLine = try #require(session.line?.route)
        session.move(.start, to: Self.distances[1])
        session.move(.end, to: Self.distances[6])
        await session.beginStretch()
        await session.straightenStretch()
        #expect(session.steps.count == turned.count + 2, "precondition: the two cuts are a step under the stretch")

        await session.undo()
        #expect(session.steps == turned)
        #expect(session.trim == Self.distances[1]...Self.distances[6])

        // A stretch picked out and left alone is no change of its own.
        await session.beginStretch()
        await session.endStretch()
        #expect(session.trim == Self.distances[1]...Self.distances[6])

        await session.undo()
        #expect(session.steps == turned, "the cuts were the newer change")
        expectUncut(session)
        #expect(session.canUndo)
        #expect(await session.editedLine()?.route == turnedLine)

        await session.undo()
        #expect(session.steps.isEmpty)
        #expect(session.trim == 0...Self.distances[8])
        #expect(!session.canUndo)
        #expect(await session.editedLine()?.route == Array(Self.route[0...8]))
    }

    @Test("a hike saved with a step and a cut gives back the cut first, and each save writes what is left")
    func aSavedStepAndCut() async throws {
        let context = try Fixture.modelContext()
        let hike = try savedHike(in: context)
        let first = await visit(hike, in: context)
        await first.reverse()
        first.move(.end, to: Self.distances[8])
        #expect(await first.save(to: destination(for: hike, in: context)))

        let second = await visit(hike, in: context)
        #expect(!second.hasChanges, "precondition")
        await second.undo()
        #expect(second.steps == [.reverse])
        expectUncut(second)
        #expect(second.hasChanges)
        #expect(await second.save(to: destination(for: hike, in: context)))
        #expect(hike.route == second.line?.route)
        #expect(hike.route.map(\.latitude) == Self.route.reversed().map(\.latitude))
        #expect(hike.routeEdit?.routeSteps == [.reverse])
        #expect(hike.routeEdit?.trim == nil)

        let third = await visit(hike, in: context)
        third.move(.start, to: Self.distances[3])
        #expect(third.hasChanges)
        await third.undo()
        #expect(!third.hasChanges, "with this visit's cut gone, the hike is as it was saved")
        #expect(third.canUndo)
        await third.undo()
        #expect(third.hasChanges, "a saved step left out is a change to save")
        #expect(await third.save(to: destination(for: hike, in: context)))
        #expect(hike.route == Self.route)
        #expect(!hike.hasOriginalRoute)
    }

    @Test("a pause taken off the line's own end, which moves no handle, is a change of its own")
    func aPauseTakenOffAnEnd() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, route: Self.drivenHome)
        try context.save()
        let session = await visit(hike, in: context)
        await session.beginStretch()
        await session.straightenStretch()
        let made = session.steps
        let straightened = try #require(session.line?.route)
        let drive = try #require(session.line?.carriedEnds.trailing)
        session.takeOff(drive, at: .end)
        #expect(session.endMeters == session.totalMeters, "precondition: the handle is where it was")
        #expect(session.isTrimmed)

        await session.undo()
        #expect(session.steps == made)
        expectUncut(session)
        #expect(!session.hasTakenOff(drive, at: .end), "so the drive is offered again")
        #expect(session.spot(of: .end)?.coordinate.latitude == Self.drivenHome.last?.latitude)
        #expect(await session.editedLine()?.route == straightened)

        session.takeOff(drive, at: .end)
        session.move(.start, to: Self.distances[1])
        await session.reverse()
        await session.undo()
        #expect(session.pausesTakenOff == .end)
        #expect(session.startMeters == Self.distances[1])

        await session.undo()
        #expect(session.steps == made)
        expectUncut(session)
        await session.undo()
        #expect(session.steps.isEmpty)
        #expect(!session.hasChanges)
    }

    @Test("Undo waits for a step being worked out and for a save, which writes the cut it was tapped with")
    func nothingIsTakenBackMeanwhile() async throws {
        let context = try Fixture.modelContext()
        let hike = try savedHike(in: context)
        let session = await visit(hike, in: context)
        await session.reverse()
        session.move(.end, to: Self.distances[8])
        let held = HeldRouteTrimWork()

        session.measure = held.measure
        let doubling = Task { await session.goOutAndBack() }
        await settleDelegateHop(until: "the step's line is measured") { held.heldCount == 1 }
        await session.undo()
        #expect(session.trim == 0...Self.distances[8])
        held.letOneGo()
        await doubling.value
        #expect(session.steps == [.reverse, .trim(0...Self.distances[8], endPauses: []), .outAndBack])

        session.move(.start, to: Self.distances[2])
        session.edit = held.edit
        let saving = Task { await session.save(to: destination(for: hike, in: context)) }
        await settleDelegateHop(until: "the save's line is worked out") { held.heldCount == 1 }
        await session.undo()
        #expect(session.startMeters == Self.distances[2])
        held.letOneGo()
        #expect(await saving.value)
        #expect(hike.routeEdit?.routeSteps == session.steps)
        #expect(hike.routeEdit?.trim == session.trim)
    }

    @Test("a start handle put back is no new start for a loop")
    func aLoopsStartPutBack() async throws {
        let context = try Fixture.modelContext()
        let loop = Fixture.hike(in: context, route: Fixture.loopRoute)
        try context.save()
        let session = await visit(loop, in: context)
        await session.reverse()
        session.move(.start, to: session.totalMeters / 4)
        #expect(session.canStartLoopAtCut)

        await session.undo()

        #expect(session.steps == [.reverse])
        expectUncut(session)
        #expect(!session.canStartLoopAtCut)
    }

    @Test("a line the other device saves meanwhile brings its own cut and step, and those are what is taken back")
    func aLineThatArrives() async throws {
        let context = try Fixture.modelContext()
        let hike = try savedHike(in: context)
        let session = await visit(hike, in: context)
        await session.goOutAndBack()
        session.move(.end, to: Self.distances[4])
        let elsewhere = await visit(hike, in: context)
        await elsewhere.reverse()
        elsewhere.move(.start, to: Self.distances[2])
        #expect(await elsewhere.save(to: destination(for: hike, in: context)))
        let arrived = await RouteEditSources.reading(hike, drawn: hike.route, in: context.container)
        let held = HeldRouteTrimWork()
        session.measure = held.measure

        let loading = Task { await session.load(arrived) }
        await settleDelegateHop(until: "the new line is measured") { held.heldCount == 1 }
        // Only the load is held back.
        session.measure = RouteTrimLine.measuring(_:under:steps:)
        await session.undo()
        #expect(session.steps == [.outAndBack])
        expectUncut(session)
        held.letOneGo()
        await loading.value

        #expect(session.steps == [.reverse])
        #expect(session.trim == Self.distances[2]...session.totalMeters, "the old line's cut is no matter to this one")
        #expect(!session.hasChanges)

        await session.undo()
        #expect(session.steps == [.reverse])
        expectUncut(session)
        await session.undo()
        #expect(session.steps.isEmpty)
        #expect(session.line?.route == Self.route)
        #expect(session.hasChanges)
    }
}
