//
//  RouteStepsTests+Ends.swift
//  OpenHikesDataTests
//
//  A stretch that stops a hair short of an end of the line reaches it, and one
//  that leaves ground there, however little, goes on drawing the line a saved
//  hike has.
//

import Foundation
@testable import OpenHikesData
import RealModule
import Testing

// swiftlint:disable no_magic_numbers

extension RouteStepsTests {
    /// Legs of no one length, so that a line cut between two points measures a
    /// rounding more or less than the cut.
    private static let uneven: [RouteCoordinate] = (0...60).map { index in
        point(Double(index) * 0.09 + sin(Double(index) * 2) * 0.03, north: cos(Double(index)) * 0.02, at: Double(index))
    }

    /// The line with a point of its own a hair from each end.
    private static let crowdedEnds = [line[0], point(hair, at: 1)]
        + line[1...9]
        + [point(10 - hair, at: 599), line[10]]
    private static let hairMeters = 0.3
    private static let hair = hairMeters / step

    @Test("a stretch redrawn up to an end the cut before it made lands, wherever the cut fell")
    func aStretchUpToACut() throws {
        let distances = RouteTrim.distances(along: Self.uneven)
        let between = (20..<60).map { (distances[$0] + distances[$0 + 1]) / 2 }
        let besideAPoint = (20..<60).map { distances[$0] - Self.hairMeters }

        for cut in between + besideAPoint {
            let trim = RouteStep.trim(0...cut, endPauses: [])
            let ended = try #require(RouteSteps.applying(trim, to: Self.uneven).last)

            let applied = RouteSteps.applying([trim, .replace((cut - 60)...cut, with: Self.detour)], to: Self.uneven)

            #expect(applied.lastStepChangedLine, "cut at \(cut) m")
            #expect(applied.route.last.map { Self.places([$0]) } == Self.places([ended]))
            #expect(applied.route.last?.timestamp == ended.timestamp)
            #expect(applied.route.last?.isInferred == true)
        }
    }

    @Test("a stretch that begins a hair past the line's start is redrawn from it")
    func aStretchFromTheStart() {
        let short = RouteSteps.applying(.replace(Self.hairMeters...(Self.step * 2), with: Self.detour), to: Self.line)

        #expect(short == RouteSteps.applying(.replace(0...(Self.step * 2), with: Self.detour), to: Self.line))
    }

    @Test("a stretch taken out to within a hair of an end is the cut it would be at the end")
    func aStretchTakenOutBesideAnEnd() {
        let fromTheStart = RouteSteps.applying(.pause(Self.hairMeters...(Self.step * 3)), to: Self.line)
        let offTheEnd = RouteSteps.applying(
            .pause((Self.step * 6)...(Self.total - Self.hairMeters)),
            to: Self.line
        )

        #expect(fromTheStart == RouteTrim.trimmed(Self.line, keeping: (Self.step * 3)...Self.total))
        #expect(offTheEnd == RouteTrim.trimmed(Self.line, keeping: 0...(Self.step * 6)))
    }

    @Test("a saved step that left a hair of the line at its end still leaves it")
    func aHairLeftAtAnEnd() {
        let crowded = Self.crowdedEnds
        let total = crowded.lengthMeters
        let nearStart = (Self.hairMeters - 0.1)...(Self.step * 3)
        let nearEnd = (Self.step * 7)...(total - Self.hairMeters + 0.1)
        var resumedEarly = crowded[4]
        resumedEarly.boundary = .paused
        var resumedLate = crowded[11]
        resumedLate.boundary = .paused

        #expect(
            RouteSteps.applying(.pause(nearStart), to: crowded)
                == Array(crowded[0...1]) + [resumedEarly] + Array(crowded[5...])
        )
        #expect(
            RouteSteps.applying(.pause(nearEnd), to: crowded)
                == Array(crowded[0...8]) + [resumedLate, crowded[12]]
        )
        #expect(
            RouteSteps.applying(.replace(nearStart, with: .straight), to: crowded)
                == Array(crowded[0...1]) + [Self.inferred(crowded[4])] + Array(crowded[5...])
        )
        #expect(
            RouteSteps.applying(.replace(nearEnd, with: .straight), to: crowded)
                == Array(crowded[0...8]) + [Self.inferred(crowded[11]), crowded[12]]
        )
    }
}

// swiftlint:enable no_magic_numbers
