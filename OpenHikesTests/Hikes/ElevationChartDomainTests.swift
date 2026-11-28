//
//  ElevationChartDomainTests.swift
//  OpenHikesTests
//
//  The elevation graph's y-scale. It hugs the trail, so a long trail's
//  profile fills the plot and does not lie along the bottom of an axis that
//  starts at sea level, and it never spans less than a hundred metres, so a
//  level trail is not drawn as a mountain range.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@MainActor
@Suite("Elevation chart domain")
struct ElevationChartDomainTests {
    /// A walk north through `heights`, a kilometre and a bit between each.
    private static func profile(_ heights: [Double?]) -> RouteProfile {
        RouteProfile(
            route: heights.enumerated().map { index, height in
                RouteCoordinate(latitude: 47.6 + Double(index) * 0.01, longitude: 12.9, elevation: height)
            }
        )
    }

    @Test("a mountain trail fills the plot: its heights and a margin, and no more")
    func hugsTheTrail() {
        let domain = ElevationChartView.elevationDomain(Self.profile([600, 1400, 900]))

        // A tenth of the 800 m it spans, either side.
        #expect(domain.lowerBound.isApproximatelyEqual(to: 520, absoluteTolerance: 0.001))
        #expect(domain.upperBound.isApproximatelyEqual(to: 1480, absoluteTolerance: 0.001))
    }

    /// However long the trail: the scale was worked out from the plot's
    /// width once, and a long trail's profile lay along the bottom of it.
    @Test("the scale is the same however far apart the heights are walked")
    func lengthDoesNotFlattenTheProfile() {
        let short = Self.profile([600, 1400, 900])
        let long = Self.profile([600, 800, 1000, 1200, 1400, 1300, 1200, 1100, 1000, 900])

        #expect(ElevationChartView.elevationDomain(short) == ElevationChartView.elevationDomain(long))
    }

    @Test("a level trail keeps its scale: the axis spans a hundred metres at least, centred on the trail")
    func aLevelTrailIsNotAMountainRange() {
        let domain = ElevationChartView.elevationDomain(Self.profile([500, 520, 505]))

        let span = ElevationChartView.minimumSpanMeters
        let padding = span * ElevationChartView.domainPaddingFraction
        #expect(domain.lowerBound.isApproximatelyEqual(to: 510 - span / 2 - padding, absoluteTolerance: 0.001))
        #expect(domain.upperBound.isApproximatelyEqual(to: 510 + span / 2 + padding, absoluteTolerance: 0.001))
    }

    @Test("a trail at one height is drawn across the middle of the plot")
    func oneHeightIsCentered() {
        let domain = ElevationChartView.elevationDomain(Self.profile([730, 730, 730]))

        #expect(((domain.lowerBound + domain.upperBound) / 2).isApproximatelyEqual(to: 730, absoluteTolerance: 0.001))
        #expect(domain.upperBound - domain.lowerBound > ElevationChartView.minimumSpanMeters)
    }

    @Test("a trail with no heights has a scale all the same")
    func noHeightsStillHasAScale() {
        #expect(ElevationChartView.elevationDomain(Self.profile([nil, nil])) == 0...1)
    }
}
