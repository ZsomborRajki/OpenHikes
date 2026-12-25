//
//  GridBoxTests.swift
//  OpenHikesTests
//
//  The one test of a straight step against a box that the day hikes and the
//  trail graph share. Overpass's box counts a way that only reaches its
//  edge, so a step along an edge and a step through a corner are both in.
//

@testable import OpenHikes
import Testing

@Suite("Grid box")
struct GridBoxTests {
    private let box = GridBox(south: 0, west: 0, north: 10, east: 10)

    @Test
    func aStepThroughTheBoxTouchesIt() {
        #expect(box.touches(from: (-5, 5), step: (20, 0)))
        #expect(box.touches(from: (-5, -5), step: (20, 20)))
    }

    @Test
    func longitudeRunsEastAndLatitudeRunsNorth() {
        let valley = GridBox(south: 47, west: 12, north: 48, east: 14)
        #expect(valley.touches(from: (10, 47.5), step: (6, 0)))
        #expect(!valley.touches(from: (47.5, 10), step: (0, 6)))
    }

    @Test
    func aStepInsideTheBoxTouchesIt() {
        #expect(box.touches(from: (2, 2), step: (3, 4)))
    }

    @Test
    func aStepAlongAnEdgeTouchesIt() {
        #expect(box.touches(from: (-5, 10), step: (20, 0)))
        #expect(box.touches(from: (0, -5), step: (0, 20)))
    }

    @Test
    func aStepThroughACornerTouchesIt() {
        // From (−5, 5) to (5, −5), meeting the box only at (0, 0).
        #expect(box.touches(from: (-5, 5), step: (10, -10)))
    }

    @Test
    func aStepThatStopsShortOfTheBoxDoesNot() {
        #expect(!box.touches(from: (-5, 5), step: (4, 0)))
    }

    @Test
    func aStepBesideTheBoxDoesNot() {
        #expect(!box.touches(from: (-5, 11), step: (20, 0)))
        #expect(!box.touches(from: (-5, 6), step: (10, 10)))
    }
}
