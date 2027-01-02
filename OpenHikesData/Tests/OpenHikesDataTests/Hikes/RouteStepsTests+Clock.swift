//
//  RouteStepsTests+Clock.swift
//  OpenHikesDataTests
//
//  The time a line keeps through its steps, and the steps that would make
//  nothing of it: a pause a new way draws over, or one standing at the edge
//  of a stretch, a clock carried through a step that clears it, a cut inside
//  a way drawn with no times, and a line doubled back once too often.
//

import CoreLocation
import Foundation
@testable import OpenHikesData
import RealModule
import Testing

// swiftlint:disable no_magic_numbers

extension RouteStepsTests {
    /// The line, with a pause of eleven minutes between its fifth and sixth
    /// points: nine minutes walked in all.
    static let pausedLine: [RouteCoordinate] = (0...10).map { index in
        let paused = index >= 5 ? 600.0 : 0
        return point(Double(index), at: Double(index) * 60 + paused, resumed: index == 5)
    }

    // MARK: A pause under a new way

    @Test("a stretch drawn over a pause keeps the time it stood paused, as a pause where the stretch begins")
    func aPauseDrawnOver() throws {
        #expect(RouteTrim.recordedSeconds(of: Self.pausedLine) == 540, "precondition: nine minutes walked")
        let stretch = (Self.step * 3)...(Self.step * 6)

        let straightened = RouteSteps.applying(.replace(stretch, with: .straight), to: Self.pausedLine)

        #expect(RouteTrim.recordedSeconds(of: straightened) == 540, "the pause still leaves its time out")
        let pause = try #require(straightened.firstIndex(where: \.isPauseBoundary) as Int?)
        #expect(straightened.filter(\.isPauseBoundary).count == 1, "one pause, as there was")
        #expect(pause == 4, "standing on the point the stretch begins at")
        #expect(Self.places([straightened[pause]]) == Self.places([Self.pausedLine[3]]))
        #expect(straightened[pause].timestamp == Self.pausedLine[3].timestamp?.addingTimeInterval(660))
        // The pause stood still on the line; the straight way across is
        // ground, from the fourth point to the eighth.
        #expect(straightened.lengthMeters.isApproximatelyEqual(to: Self.step * 10, absoluteTolerance: 0.01))

        let around = RouteSteps.applying(.replace(stretch, with: Self.detour), to: Self.pausedLine)
        #expect(RouteTrim.recordedSeconds(of: around) == 540)
        let unpaused = RouteSteps.applying(.replace(stretch, with: .straight), to: Self.line)
        let paused = unpaused.contains(where: \.isPauseBoundary)
        #expect(!paused, "a stretch with no pause in it gets none")
    }

    // MARK: A clock carried

    @Test("the time a step takes off is carried through a step that clears the clock")
    func aClockCarried() {
        let taken = (Self.step * 3)...(Self.step * 6)

        let removed = RouteSteps.applying([.pause(taken)], to: Self.line)
        let removedThenTurned = RouteSteps.applying([.pause(taken), .reverse], to: Self.line)
        let closed = RouteSteps.applying([.closeLoop(.straight)], to: Self.line)

        #expect(removed.recordedSeconds == 420)
        #expect(RouteTrim.recordedSeconds(of: removedThenTurned.route) == 0, "precondition: the clock is gone")
        #expect(removedThenTurned.recordedSeconds == 420)
        #expect(closed.recordedSeconds == 600, "a way home nobody recorded adds no time")
        #expect(RouteSteps.applying([], to: Self.line).recordedSeconds == 600)
    }

    // MARK: Nothing to make

    @Test("a line that already ends where it began is not doubled back, across a pause that moved it or not")
    func noWayBackFromHome() {
        // Out along the equator and carried back home inside a pause.
        let home = Self.point(0.2, at: 3600, resumed: true)
        let carried = Self.line + [home]
        #expect(RouteShape.of(route: carried) == nil, "precondition: a pause that moved the walk leaves no shape")
        #expect(RouteSteps.endsMeet(carried))

        #expect(RouteSteps.applying(.outAndBack, to: carried) == carried)
        let twice = RouteSteps.applying([.outAndBack, .outAndBack], to: Self.line)
        #expect(twice.route.count == Self.line.count * 2 - 1)
        #expect(!twice.lastStepChangedLine)
        #expect(RouteSteps.applying([.outAndBack], to: Self.line).lastStepChangedLine)
    }

    @Test("steps never leave a line more than twice its points and the paths they carry")
    func aLineDoubledOnce() {
        let count = 7000
        let long = (0..<count).map { Self.point(Double($0) / 100) }
        let length = long.lengthMeters
        // Doubled back, then cut short of home, so it may be doubled again.
        let steps: [RouteStep] = [.outAndBack, .trim(0...(length * 2 - 500), endPauses: []), .outAndBack]

        let applied = RouteSteps.applying(steps, to: long)

        #expect(RouteSteps.applying(Array(steps.prefix(2)), to: long).route == applied.route)
        #expect(!applied.lastStepChangedLine)
        #expect(applied.route.count <= RouteSteps.maximumPoints(from: count))
    }

    // MARK: A pause at the edge

    /// Five points walked, a ride inside a pause to forty steps east, and
    /// three points walked on from there.
    static let rideLine: [RouteCoordinate] = (0...4).map { point(Double($0), at: Double($0) * 60) }
        + [point(40, at: 2040, resumed: true)]
        + (41...43).map { point(Double($0), at: 2040 + Double($0 - 40) * 60) }

    @Test("a pause at the edge of a stretch stays on its side, so the ride is never drawn as walked ground")
    func aRideAtTheEdge() {
        let walked = Self.rideLine.lengthMeters
        #expect(walked.isApproximatelyEqual(to: Self.step * 7, absoluteTolerance: 0.01), "precondition")

        let afterTheRide = (Self.step * 4)...(Self.step * 6)
        let beforeTheRide = (Self.step * 2)...(Self.step * 4)
        let fromTheRide = RouteSteps.applying(.replace(afterTheRide, with: .straight), to: Self.rideLine)
        let toTheRide = RouteSteps.applying(.replace(beforeTheRide, with: .straight), to: Self.rideLine)

        #expect(fromTheRide.lengthMeters.isApproximatelyEqual(to: walked, absoluteTolerance: 0.01))
        #expect(toTheRide.lengthMeters.isApproximatelyEqual(to: walked, absoluteTolerance: 0.01))
        #expect(fromTheRide.filter(\.isPauseBoundary).count == 1)
        #expect(toTheRide.filter(\.isPauseBoundary).count == 1)

        // Driven to the trailhead inside a pause, then walked: a stretch from
        // the very start begins where the walk did.
        let driven = [Self.point(0, at: 0), Self.point(30, at: 1800, resumed: true)]
            + (31...33).map { Self.point(Double($0), at: 1800 + Double($0 - 30) * 60) }
        let redrawn = RouteSteps.applying(.replace(0...Self.step, with: .straight), to: driven)
        #expect(redrawn.lengthMeters.isApproximatelyEqual(to: Self.step * 3, absoluteTolerance: 0.01))
        #expect(Array(redrawn.prefix(2)) == Array(driven.prefix(2)), "the drive is still a pause")
    }

    @Test("a stretch taken out of an end as far as a pause takes the pause with it")
    func aStretchTakenOutUpToAPause() {
        let ride = Self.rideLine
        let atTheRide = Self.step * 4
        let total = ride.lengthMeters

        let offTheEnd = RouteSteps.applying([.pause(atTheRide...total)], to: ride)
        let fromTheStart = RouteSteps.applying([.pause(0...atTheRide)], to: ride)

        #expect(offTheEnd.route == RouteTrim.trimmed(ride, keeping: 0...atTheRide))
        #expect(offTheEnd.route == Array(ride[0...4]), "ending where the hiker stopped walking")
        #expect(offTheEnd.recordedSeconds == 240)
        #expect(fromTheStart.route == RouteTrim.trimmed(ride, keeping: atTheRide...total))
        #expect(Self.places(fromTheStart.route) == Self.places(Array(ride[5...])), "beginning where it was resumed")
        #expect(fromTheStart.route.allSatisfy { !$0.isPauseBoundary })
    }

    @Test("the rest of a line taken out from a stretch already taken out leaves nothing past it")
    func twoStretchesTakenOutInARow() {
        let middle = RouteStep.pause((Self.step * 4)...(Self.step * 6))

        let toTheEnd = RouteSteps.applying([middle, .pause((Self.step * 4)...(Self.step * 8))], to: Self.line)
        let toTheStart = RouteSteps.applying([middle, .pause(0...(Self.step * 4))], to: Self.line)

        #expect(toTheEnd.route == Array(Self.line[0...4]))
        #expect(toTheStart.route == Array(Self.line[6...]))
    }

    @Test("a step and a cut made after the pause went stand on the ground they stood on")
    func stepsAfterAPauseTakenOff() {
        let ride = Self.rideLine
        let atTheRide = Self.step * 4
        let redrawn = RouteStep.replace(Self.step...(Self.step * 2), with: .straight)
        let cut = RouteStep.trim((Self.step * 0.5)...(Self.step * 2.5), endPauses: [])

        let offTheEnd = RouteSteps.applying([.pause(atTheRide...ride.lengthMeters), redrawn, cut], to: ride)
        let fromTheStart = RouteSteps.applying([.pause(0...atTheRide), redrawn, cut], to: ride)

        #expect(offTheEnd.route == RouteSteps.applying([redrawn, cut], to: Array(ride[0...4])).route)
        #expect(offTheEnd.route.first?.longitude.isApproximatelyEqual(to: 0.0005, absoluteTolerance: 1e-9) == true)
        #expect(offTheEnd.route.last?.longitude.isApproximatelyEqual(to: 0.0025, absoluteTolerance: 1e-9) == true)
        #expect(fromTheStart.route.first?.longitude.isApproximatelyEqual(to: 0.0405, absoluteTolerance: 1e-9) == true)
        #expect(fromTheStart.route.last?.longitude.isApproximatelyEqual(to: 0.0425, absoluteTolerance: 1e-9) == true)
    }

    @Test("a way home found from the far side of a pause since taken off never walks the ride")
    func aWayHomeFromAcrossAPause() {
        let ride = Self.rideLine
        let atTheRide = Self.step * 4
        let home = CLLocationCoordinate2D(latitude: 0.001, longitude: 0.02)
        let fromTheFarSide = RoutePath([ride[5].clCoordinate, home, ride[0].clCoordinate])
        let toTheFarSide = RoutePath([ride[8].clCoordinate, home, ride[4].clCoordinate])

        let closedAtTheEnd = RouteSteps.applying(
            [.pause(atTheRide...ride.lengthMeters), .closeLoop(fromTheFarSide)],
            to: ride
        ).route
        let closedAtTheStart = RouteSteps.applying([.pause(0...atTheRide), .closeLoop(toTheFarSide)], to: ride).route

        let wayBack = fromTheFarSide.points.lengthMeters
        #expect(closedAtTheEnd.lengthMeters.isApproximatelyEqual(to: atTheRide + wayBack, absoluteTolerance: 1))
        let wayRound = toTheFarSide.points.lengthMeters
        #expect(closedAtTheStart.lengthMeters.isApproximatelyEqual(to: Self.step * 3 + wayRound, absoluteTolerance: 1))
        let statistics = HikeRouteStatistics(distanceMeters: closedAtTheEnd.lengthMeters, route: closedAtTheEnd)
        #expect(statistics.inferredMeters?.isApproximatelyEqual(to: wayBack, absoluteTolerance: 1) == true)
        // A path that begins and ends on the line's own ends is walked whole.
        let whole = RoutePath([ride[4].clCoordinate, home, ride[0].clCoordinate])
        let closed = RouteSteps.applying(.closeLoop(whole), to: Array(ride[0...4]))
        #expect(closed.allSatisfy { !$0.isPauseBoundary })
    }

    @Test("a loop closed right after a cut that took a point beside the handle has no pause in it")
    func aLoopClosedAfterASnappedCut() {
        // The path is found from where the handle stands, and the router may
        // leave out an end that stands this near the trail.
        let offThePoint = 0.49
        let droppedEnd = 0.04
        func spot(at meters: Double) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: 0, longitude: meters / Self.step / 1000)
        }
        let around = CLLocationCoordinate2D(latitude: 0.001, longitude: 0.005)
        let end = Self.step * 6 + offThePoint
        let start = Self.step * 3 - offThePoint

        let cutAtTheEnd = RouteSteps.applying(
            [
                .trim(0...end, endPauses: []),
                .closeLoop(RoutePath([spot(at: end + droppedEnd), around, spot(at: 0)])),
            ],
            to: Self.line
        ).route
        let cutAtTheStart = RouteSteps.applying(
            [
                .trim(start...Self.total, endPauses: []),
                .closeLoop(RoutePath([spot(at: Self.total), around, spot(at: start - droppedEnd)])),
            ],
            to: Self.line
        ).route

        #expect(Array(cutAtTheEnd.prefix(7)) == Array(Self.line[0...6]), "precondition: the cut took the point")
        #expect(cutAtTheEnd.count > 7, "precondition: the loop is closed")
        #expect(cutAtTheEnd.allSatisfy { !$0.isPauseBoundary })
        #expect(Array(cutAtTheStart.prefix(8)) == Array(Self.line[3...10]), "precondition: the cut took the point")
        #expect(cutAtTheStart.count > 8, "precondition: the loop is closed")
        #expect(cutAtTheStart.allSatisfy { !$0.isPauseBoundary })
    }

    @Test("a line opening or closing on pauses side by side loses all of them at the edge taken out")
    func pausesSideBySide() {
        let twice = Array(Self.rideLine[0...4]) + [Self.point(20, at: 1000, resumed: true)] + Self.rideLine[5...]
        let atTheRide = Self.step * 4

        let offTheEnd = RouteSteps.applying(.pause(atTheRide...twice.lengthMeters), to: twice)
        let fromTheStart = RouteSteps.applying(.pause(0...atTheRide), to: twice)

        #expect(offTheEnd == Array(twice[0...4]))
        #expect(Self.places(fromTheStart) == Self.places(Array(twice[6...])))
        #expect(RouteSteps.applying(.pause(0...twice.lengthMeters), to: twice) == twice, "that would leave no line")
    }

    // MARK: A way drawn with no times

    @Test("a cut or a stretch taken out inside a way drawn with no times takes off its share of the crossing")
    func aCutInsideAWayRound() throws {
        let around = (Self.step * 3)...(Self.step * 6)
        let detoured = RouteSteps.applying(.replace(around, with: Self.detour), to: Self.line)
        #expect(RouteTrim.recordedSeconds(of: detoured) == 600, "precondition")
        let distances = RouteTrim.distances(along: detoured)
        // From the fourth point, over the two of the way round, back to the
        // seventh: three minutes.
        let crossing = distances[6] - distances[3]
        let inside = distances[4] + 20

        let taken = RouteSteps.applying(.pause(inside...(inside + 20)), to: detoured)
        let cut = RouteSteps.applying(.trim(0...inside, endPauses: []), to: detoured)

        let share = 180 * 20 / crossing
        #expect(RouteTrim.recordedSeconds(of: taken).isApproximatelyEqual(to: 600 - share, absoluteTolerance: 0.01))
        let kept = 180 + 180 * (inside - distances[3]) / crossing
        #expect(RouteTrim.recordedSeconds(of: cut).isApproximatelyEqual(to: kept, absoluteTolerance: 0.01))
        #expect(try #require(cut.last).isInferred, "the time is read, the point still a guess")
    }

    // MARK: What a step moves

    @Test("a stretch redrawn up to either end leaves the walk beginning and ending where it did")
    func aRedrawnEndIsNotMoved() {
        let toTheEnd = RouteSteps.applying([.replace((Self.step * 8)...Self.total, with: .straight)], to: Self.line)
        let fromTheStart = RouteSteps.applying([.replace(0...(Self.step * 2), with: Self.detour)], to: Self.line)

        #expect(toTheEnd.route.last?.isInferred == true, "precondition: the last leg is the guess")
        #expect(!toTheEnd.movesStart && !toTheEnd.movesEnd)
        #expect(!fromTheStart.movesStart && !fromTheStart.movesEnd)
    }

    @Test("the line a workout is written from is the one before its clock was taken away")
    func theClockedLine() {
        let cut = RouteStep.trim(0...(Self.step * 6), endPauses: [])

        let cutThenTurned = RouteSteps.applying([cut, .reverse], to: Self.line)

        #expect(cutThenTurned.clockedRoute == RouteSteps.applying(cut, to: Self.line))
        #expect(RouteSteps.applying([cut], to: Self.line).clockedRoute.isEmpty)
        #expect(RouteSteps.applying([.reverse, cut], to: Self.line).clockedRoute == Self.line)
    }

    @Test("a workout leaves out what a cut after the clock was taken away took off the line")
    func theClockedLineLosesWhatWasCutAfter() {
        let turned = RouteSteps.applying([.reverse], to: Self.line)
        // Turned round, the line's first two legs are the clocked line's last.
        let kept = RouteTrim.trimmed(turned.route, keeping: (Self.step * 2)...Self.total)

        let walked = RouteSteps.walked(turned.clockedRoute, stillOn: kept)

        #expect(walked == Array(Self.line.dropLast(2)))
        #expect(RouteSteps.walked(turned.clockedRoute, stillOn: turned.route) == Self.line)
    }

    @Test("a cut made before or after a stretch is redrawn with no clock still comes off the workout, and no more does")
    func aRedrawnStretchIsNotACutOne() {
        let cut = RouteStep.trim((Self.step * 2)...Self.total, endPauses: [])
        let all = Self.line.map(\.timestamp)
        // Turned round, the cut takes the walk's last two minutes.
        let rows: [(steps: [RouteStep], kept: [Date?])] = [
            ([.reverse, .replace((Self.step * 3)...(Self.step * 7), with: .straight)], all),
            ([.reverse, .replace(0...Self.total, with: Self.detour)], all),
            ([.reverse, .replace((Self.step * 3)...(Self.step * 7), with: .straight), cut], all.dropLast(2)),
            ([.reverse, cut, .replace((Self.step * 3)...(Self.step * 6), with: .straight)], all.dropLast(2)),
        ]
        for row in rows {
            let applied = RouteSteps.applying(row.steps, to: Self.line)
            let walked = RouteSteps.walked(applied.clockedRoute, stillOn: applied.route)

            #expect(walked.map(\.timestamp) == row.kept)
            let places = Set(Self.places(applied.route))
            #expect(Self.places(walked).allSatisfy(places.contains), "no fix is left on the old ground")
        }
    }

    @Test("an end cut moves the walk's time there, whatever is done to the line before or after it")
    func whereTheCutsLeaveTheWalk() {
        let both = RouteStep.trim((Self.step * 2)...(Self.step * 8), endPauses: [])
        let wholeLine: [RouteStep] = [.reverse, .closeLoop(.straight), .outAndBack]
        for step in wholeLine {
            let cut = RouteSteps.applying([both, step], to: Self.line).cutTimes
            #expect(cut.start == Self.line[2].timestamp, "\(step)")
            #expect(cut.end == Self.line[8].timestamp, "\(step)")
            #expect(RouteSteps.applying([step], to: Self.line).cutTimes == RouteSteps.CutTimes(), "\(step)")
        }
        let untimed = RouteSteps.applying([.reverse, both], to: Self.line)
        #expect(untimed.cutTimes == RouteSteps.CutTimes(), "a line with no times says nothing of when")
        let closedThenCut = RouteSteps.applying(
            [.closeLoop(.straight), .trim((Self.step * 2)...(Self.step * 12), endPauses: [])],
            to: Self.line
        )
        #expect(closedThenCut.cutTimes.start == Self.line[2].timestamp)
        #expect(closedThenCut.cutTimes.end == nil, "only the way home was cut")
    }

    @Test("a stretch redrawn over the walk's first or last fix leaves it beginning and ending when it did")
    func redrawnOverAnEndOfTheWalk() {
        let aroundTheEnd = RouteStep.replace((Self.step * 8)...(Self.step * 12), with: .straight)
        for step in [RouteStep.closeLoop(.straight), .outAndBack] {
            let applied = RouteSteps.applying([step, aroundTheEnd], to: Self.line)
            #expect(applied.lastStepChangedLine, "precondition")
            #expect(!applied.route.contains(Self.line[10]), "precondition: the last fix is gone")
            #expect(applied.cutTimes == RouteSteps.CutTimes())
        }
        var lateFix = Self.line
        lateFix[0].timestamp = nil
        let fromTheStart = RouteSteps.applying([.replace(0...(Self.step * 2), with: .straight)], to: lateFix)
        #expect(fromTheStart.cutTimes == RouteSteps.CutTimes())
    }

    @Test("a stretch redrawn over the walk's last fix takes as long as it did, and the way home no time")
    func redrawnOverTheLastFix() throws {
        let aroundTheEnd = (Self.step * 8)...(Self.step * 12)
        for step in [RouteStep.closeLoop(.straight), .outAndBack] {
            for path in [RoutePath.straight, Self.detour] {
                let applied = RouteSteps.applying([step, .replace(aroundTheEnd, with: path)], to: Self.line)
                #expect(applied.recordedSeconds == 600)
                #expect(RouteTrim.recordedSeconds(of: applied.route) == 600)
                // Half of the stretch was recorded, so half of its new ground is.
                let last = try #require(applied.route.lastIndex { $0.timestamp != nil } as Int?)
                #expect(applied.route[last].timestamp == Self.line[10].timestamp)
                #expect(applied.route[last].isInferred)
                let distances = RouteTrim.distances(along: applied.route)
                let rejoined = applied.route.lengthMeters - Self.step * 8
                let halfway = (Self.step * 8 + rejoined) / 2
                #expect(distances[last].isApproximatelyEqual(to: halfway, absoluteTolerance: 0.1))

                let over = RouteStep.replace((Self.step * 7)...(halfway + 20), with: .straight)
                let again = RouteSteps.applying([step, .replace(aroundTheEnd, with: path), over], to: Self.line)
                #expect(again.lastStepChangedLine, "precondition")
                #expect(again.recordedSeconds == 600, "redrawn twice")
            }
        }
    }

    @Test("a cut made after the last fix was redrawn takes off the time of the ground it takes")
    func cutAfterTheLastFixWasRedrawn() {
        let steps: [RouteStep] = [.outAndBack, .replace((Self.step * 8)...(Self.step * 12), with: Self.detour)]
        let drawn = RouteSteps.applying(steps, to: Self.line).route
        let distances = RouteTrim.distances(along: drawn)
        let lastFix = distances[drawn.lastIndex { $0.timestamp != nil } ?? 0]
        func cut(at meters: Double) -> RouteSteps.Applied {
            RouteSteps.applying(steps + [.trim(0...meters, endPauses: [])], to: Self.line)
        }

        #expect(cut(at: lastFix + 20).recordedSeconds == 600)
        #expect(cut(at: lastFix + 20).cutTimes.end == nil, "only the way home was cut")
        #expect(cut(at: Self.step * 6).recordedSeconds == 360)
        #expect(cut(at: Self.step * 6).cutTimes.end == Self.line[6].timestamp)
        let inside = cut(at: (Self.step * 8 + lastFix) / 2)
        #expect(inside.recordedSeconds.isApproximatelyEqual(to: 540, absoluteTolerance: 0.01))
    }

    @Test("a pause under a stretch redrawn over the last fix still leaves its time out")
    func aPauseUnderTheLastFix() {
        let stretch = (Self.step * 3)...(Self.step * 11)
        let steps: [RouteStep] = [.outAndBack, .replace(stretch, with: Self.detour)]

        let applied = RouteSteps.applying(steps, to: Self.pausedLine)

        #expect(applied.lastStepChangedLine, "precondition")
        #expect(applied.recordedSeconds == 540)
        #expect(RouteTrim.recordedSeconds(of: applied.route) == 540)
        #expect(applied.route.last { $0.timestamp != nil }?.timestamp == Self.pausedLine[10].timestamp)
        #expect(applied.route.filter(\.isPauseBoundary).count == 2, "the stretch's, and the one on the way back")
    }
}

// swiftlint:enable no_magic_numbers
