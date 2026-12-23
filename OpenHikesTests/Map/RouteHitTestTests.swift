//
//  RouteHitTestTests.swift
//  OpenHikesTests
//
//  Which line a thumb landed on, without a map. The half that needs a real
//  `MKMapView`, that the lines are installed and a tap reaches this at all, is
//  `MapCoordinatorTests+RouteTap.swift`'s and
//  `MapCoordinatorTests+CommunityRoutes.swift`'s.
//

import CoreGraphics
@testable import OpenHikes
import Testing

@Suite("Route hit test")
struct RouteHitTestTests {
    /// A fingertip, the same number the map uses.
    private static let tolerance: CGFloat = 22

    /// A horizontal line across the middle of a notional screen.
    private static let across = [CGPoint(x: 0, y: 100), CGPoint(x: 300, y: 100)]

    @Test("a tap on the line hits it")
    func aTapOnTheLineHits() {
        let index = RouteHitTest.nearest(
            to: CGPoint(x: 150, y: 100),
            among: [Self.across],
            tolerance: Self.tolerance
        )

        #expect(index == 0)
    }

    /// A line three points wide that had to be hit exactly could not be tapped.
    @Test("a tap near the line hits it")
    func aTapNearTheLineHits() {
        let index = RouteHitTest.nearest(
            to: CGPoint(x: 150, y: 115),
            among: [Self.across],
            tolerance: Self.tolerance
        )

        #expect(index == 0)
    }

    @Test("a tap well away from the line misses")
    func aDistantTapMisses() {
        let index = RouteHitTest.nearest(
            to: CGPoint(x: 150, y: 200),
            among: [Self.across],
            tolerance: Self.tolerance
        )

        #expect(index == nil)
    }

    /// Two trails along one valley floor overlap on screen, and the hiker aims at
    /// what is under their thumb, not at whichever the query returned first.
    @Test("the nearest of two overlapping lines wins")
    func theNearestLineWins() {
        let far = [CGPoint(x: 0, y: 90), CGPoint(x: 300, y: 90)]
        let near = [CGPoint(x: 0, y: 108), CGPoint(x: 300, y: 108)]

        let index = RouteHitTest.nearest(
            to: CGPoint(x: 150, y: 110),
            among: [far, near],
            tolerance: Self.tolerance
        )

        #expect(index == 1)
    }

    /// Which of the two does not matter, only that it is the same one on every
    /// tap.
    @Test("an exact tie keeps the first line")
    func aTieIsStable() {
        let above = [CGPoint(x: 0, y: 90), CGPoint(x: 300, y: 90)]
        let below = [CGPoint(x: 0, y: 110), CGPoint(x: 300, y: 110)]

        let index = RouteHitTest.nearest(
            to: CGPoint(x: 150, y: 100),
            among: [above, below],
            tolerance: Self.tolerance
        )

        #expect(index == 0)
    }

    /// Where a distance to each segment and one to the straight line between the
    /// ends disagree.
    @Test("a tap on the far leg of a bend hits it")
    func aBendIsMeasuredPerSegment() {
        let bend = [
            CGPoint.zero,
            CGPoint(x: 100, y: 0),
            CGPoint(x: 100, y: 200),
        ]

        let index = RouteHitTest.nearest(
            to: CGPoint(x: 102, y: 150),
            among: [bend],
            tolerance: Self.tolerance
        )

        #expect(index == 0)
    }

    @Test("nothing drawn is nothing hit")
    func nothingDrawnIsNothingHit() {
        #expect(
            RouteHitTest.nearest(
                to: CGPoint(x: 10, y: 10),
                among: [],
                tolerance: Self.tolerance
            ) == nil
        )
        #expect(RouteHitTest.distance(from: CGPoint(x: 10, y: 10), to: []) == nil)
    }
}
