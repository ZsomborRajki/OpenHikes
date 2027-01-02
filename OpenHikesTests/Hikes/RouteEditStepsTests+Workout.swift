//
//  RouteEditStepsTests+Workout.swift
//  OpenHikesTests
//
//  The line Health's workout is written from, where a stretch is redrawn
//  after a step that took the line's clock.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

extension RouteEditStepsTests {
    /// The same walk with a pause of eleven minutes before its sixth point.
    private static let pausedWalk = route.enumerated().map { index, point in
        var point = point
        if index >= 5 { point.timestamp?.addTimeInterval(Line.walkSeconds) }
        if index == 5 { point.boundary = .paused }
        return point
    }

    private static func edited(
        _ line: [RouteCoordinate],
        _ steps: [RouteStep]
    ) throws -> EditedLine {
        let applied = RouteSteps.applying(steps, to: line)
        #expect(applied.lastStepChangedLine, "precondition")
        return try #require(EditedLine(
            applied,
            steps: steps,
            distances: RouteTrim.distances(along: applied.route),
            cuts: EditedLine.Cuts(),
            replacing: line,
            recordedBefore: RouteTrim.recordedSeconds(of: line)
        ))
    }

    /// What Health makes of the workout: its span, less its pauses.
    private static func healthSeconds(of line: EditedLine) throws -> TimeInterval {
        let times = line.workoutRoute.compactMap(\.timestamp)
        let start = try #require(times.first)
        let end = try #require(times.last)
        let pauses = HikeWorkoutPauses.pauses(in: line.workoutRoute, from: start, to: end)
        return end.timeIntervalSince(start) - pauses.reduce(0) { $0 + $1.duration }
    }

    @Test("a stretch redrawn once the line's clock is gone keeps its minutes and its pause in the workout")
    func redrawnAfterTheClockWent() throws {
        let overTheOldEnd = Self.distances[8]...(Self.distances[10] + Self.distances[2])
        let aroundTheJoin = Self.distances[3]...(Self.distances[10] + Self.distances[7])
        let rows: [(line: [RouteCoordinate], steps: [RouteStep], seconds: TimeInterval)] = [
            (Self.route, [.outAndBack, .reverse, .replace(overTheOldEnd, with: .straight)], 600),
            (Self.route, [
                .closeLoop(.straight), .startAt(Self.distances[5]), .replace(aroundTheJoin, with: .straight),
            ], 600),
            (Self.pausedWalk, [.reverse, .replace(Self.distances[3]...Self.distances[7], with: .straight)], 540),
        ]
        for row in rows {
            let edited = try Self.edited(row.line, row.steps)

            #expect(edited.removedSeconds == 0, "the hike's active time is the recording's")
            #expect(RouteTrim.recordedSeconds(of: row.line) == row.seconds, "precondition")
            #expect(RouteTrim.recordedSeconds(of: edited.workoutRoute) == row.seconds)
            #expect(try Self.healthSeconds(of: edited) == row.seconds)
            #expect(edited.workoutRoute.compactMap(\.timestamp) == row.line.compactMap(\.timestamp))
        }
    }
}
