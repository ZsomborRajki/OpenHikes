//
//  PlaneSegmentTests.swift
//  OpenHikesTests
//

import CoreGraphics
@testable import OpenHikes
import RealModule
import Testing

@Suite("Plane segment")
struct PlaneSegmentTests {
    /// A horizontal line across the middle of a notional screen.
    private static let across = PlaneSegment(start: CGPoint(x: 0, y: 100), end: CGPoint(x: 300, y: 100))

    @Test("beside the segment, the nearest point is straight across")
    func besideTheSegment() {
        let nearest = Self.across.nearest(to: CGPoint(x: 75, y: 115))

        #expect(nearest.fraction.isApproximatelyEqual(to: 0.25, absoluteTolerance: 1e-12))
        #expect(nearest.distance.isApproximatelyEqual(to: 15, absoluteTolerance: 1e-12))
    }

    /// On the infinite line through the two ends, both points are no distance
    /// away.
    @Test("past an end, that end is the nearest point")
    func pastTheEnds() {
        let beyond = Self.across.nearest(to: CGPoint(x: 400, y: 100))
        let before = Self.across.nearest(to: CGPoint(x: -30, y: 140))

        #expect(beyond.fraction == 1)
        #expect(beyond.distance.isApproximatelyEqual(to: 100, absoluteTolerance: 1e-12))
        #expect(before.fraction == 0)
        #expect(before.distance.isApproximatelyEqual(to: 50, absoluteTolerance: 1e-12))
    }

    @Test("a segment of no length is measured from its one point")
    func noLength() {
        let spot = PlaneSegment(start: CGPoint(x: 50, y: 50), end: CGPoint(x: 50, y: 50))
        let nearest = spot.nearest(to: CGPoint(x: 55, y: 50))

        #expect(nearest.fraction == 0)
        #expect(nearest.distance.isApproximatelyEqual(to: 5, absoluteTolerance: 1e-12))
    }

    @Test("a segment whose end is not a number is measured from its start")
    func anEndThatIsNotANumber() {
        let broken = PlaneSegment(start: .zero, end: CGPoint(x: CGFloat.nan, y: 1))

        #expect(broken.distance(to: CGPoint(x: 3, y: 4)).isApproximatelyEqual(to: 5, absoluteTolerance: 1e-12))
    }

    @Test(
        "the plain and the squared distance are the nearest point's",
        arguments: [CGPoint(x: 75, y: 115), CGPoint(x: 400, y: 100), CGPoint(x: -30, y: 140), CGPoint(x: 20, y: 100)]
    )
    func theThreeAgree(point: CGPoint) {
        let distance = Self.across.nearest(to: point).distance

        #expect(Self.across.distance(to: point) == distance)
        let squared = Self.across.squaredDistance(to: point)
        #expect(squared.isApproximatelyEqual(to: distance * distance, absoluteTolerance: 1e-9))
    }
}
