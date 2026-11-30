//
//  SquareStepClipTests.swift
//  OpenHikesTests
//
//  The one test of a straight step against a box that the day hikes and the
//  trail graph share. Overpass's box counts a way that only reaches its
//  edge, so a step along an edge and a step through a corner are both in.
//

@testable import OpenHikes
import Testing

@Suite("Square step clip")
struct SquareStepClipTests {
    /// The box from (0, 0) to (10, 10).
    static func touches(from start: (Double, Double), step: (Double, Double)) -> Bool {
        SquareStepClip(west: 0, south: 0, east: 10, north: 10)
            .touches(from: (x: start.0, y: start.1), step: (x: step.0, y: step.1))
    }

    @Test
    func aStepThroughTheBoxTouchesIt() {
        #expect(Self.touches(from: (-5, 5), step: (20, 0)))
        #expect(Self.touches(from: (-5, -5), step: (20, 20)))
    }

    @Test
    func aStepInsideTheBoxTouchesIt() {
        #expect(Self.touches(from: (2, 2), step: (3, 4)))
    }

    @Test
    func aStepAlongAnEdgeTouchesIt() {
        #expect(Self.touches(from: (-5, 10), step: (20, 0)))
        #expect(Self.touches(from: (0, -5), step: (0, 20)))
    }

    @Test
    func aStepThroughACornerTouchesIt() {
        // From (−5, 5) to (5, −5), meeting the box only at (0, 0).
        #expect(Self.touches(from: (-5, 5), step: (10, -10)))
    }

    @Test
    func aStepThatStopsShortOfTheBoxDoesNot() {
        #expect(!Self.touches(from: (-5, 5), step: (4, 0)))
    }

    @Test
    func aStepBesideTheBoxDoesNot() {
        #expect(!Self.touches(from: (-5, 11), step: (20, 0)))
        #expect(!Self.touches(from: (-5, 6), step: (10, 10)))
    }
}
