//
//  MapCoordinatorTests+SheetInsets.swift
//  OpenHikesTests
//
//  Where the "my location" button ends up, given where the sheet is, and the
//  credit line with it, which is constrained to its pill.
//
//  The button's bottom is pinned to the map's top edge, so the constraint's
//  constant is a Y on the axis `SheetMetrics.topY` reports in. The test maps
//  are 390x844 with no window, so `safeAreaInsets.top` is 0 and the button can
//  climb until its own height plus its spacing.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import RealModule
import Testing
import UIKit

private final class MeasuredPill: UIView {
    private(set) var measurements = 0

    override var intrinsicContentSize: CGSize {
        measurements += 1
        return super.intrinsicContentSize
    }
}

extension MapCoordinatorTests {
    @Test("a sheet position measures the pill once for both the clamp and the fade")
    func oneMeasurementPerSheetPosition() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let pill = MeasuredPill()
        coordinator.trackingButton = pill
        let before = pill.measurements
        coordinator.applySheetTop(on: map)
        #expect(pill.measurements == before + 1)
    }

    @Test("the tracking button follows the sheet's top edge")
    func trackingButtonFollowsTheSheet() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let constraint = try #require(coordinator.trackingBottomConstraint)
        let spacing: CGFloat = 16

        sheetMetrics.topY = 700
        coordinator.applySheetTop(on: map)
        #expect(constraint.constant == 700 - spacing)

        // Just above the midpoint, where the medium detent rests on a tall
        // phone.
        let aboveMidpoint = map.bounds.height * 0.5 - 20
        sheetMetrics.topY = aboveMidpoint
        coordinator.applySheetTop(on: map)
        #expect(constraint.constant == aboveMidpoint - spacing)

        // Nearly at the top: the button stops clear of the top safe area.
        let button = try #require(coordinator.trackingButton)
        let buttonHeight = max(
            button.bounds.height,
            button.intrinsicContentSize.height
        )
        sheetMetrics.topY = 8
        coordinator.applySheetTop(on: map)
        #expect(
            constraint.constant == map.safeAreaInsets.top + buttonHeight + spacing
        )
    }

    /// The clamp that keeps the button out of the status bar must not assume
    /// that the medium detent stops below the midpoint. On a tall phone it
    /// stops a little above, and the button would be pushed down behind the
    /// sheet's edge.
    @Test("the tracking button is never pushed down into the sheet")
    func trackingButtonStaysClearOfTheSheet() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let constraint = try #require(coordinator.trackingBottomConstraint)

        for topY in stride(from: 120.0, through: map.bounds.height, by: 20) {
            sheetMetrics.topY = topY
            coordinator.applySheetTop(on: map)
            #expect(
                constraint.constant < topY,
                "the button's bottom is inside the sheet at a top of \(topY)"
            )
        }
    }

    @Test("an out-of-bounds sheet report falls back rather than being followed")
    func trackingButtonIgnoresImpossibleSheetTops() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let constraint = try #require(coordinator.trackingBottomConstraint)

        sheetMetrics.topY = 700
        coordinator.applySheetTop(on: map)
        let followed = constraint.constant

        sheetMetrics.topY = map.bounds.height + 500
        coordinator.applySheetTop(on: map)
        #expect(constraint.constant != map.bounds.height + 500 - 16)
        #expect(constraint.constant < map.bounds.height)

        // Nor before the sheet has reported anything.
        sheetMetrics.topY = 0
        coordinator.applySheetTop(on: map)
        let fallback = constraint.constant
        #expect(fallback < map.bounds.height)
        #expect(fallback != followed)
    }

    /// The last portrait reading has to be dropped, because it is plausible:
    /// it still lands on the shorter landscape map, where the guard above
    /// would follow it.
    @Test("a withdrawn sheet is forgotten rather than followed")
    func withdrawnSheetIsForgotten() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let constraint = try #require(coordinator.trackingBottomConstraint)

        settle(sheetMetrics, at: map.bounds.height * 0.45)
        coordinator.applySheetTop(on: map)
        let followed = constraint.constant
        #expect(sheetMetrics.middleRestY != nil, "precondition: the sheet was measured")

        sheetMetrics.withdraw()
        coordinator.applySheetTop(on: map)

        #expect(constraint.constant != followed, "the button stops riding a sheet that is gone")
        #expect(sheetMetrics.middleRestY == nil, "and the resting place is measured again on the way back")
    }

    @Test("a side panel moves the map's controls off the leading edge")
    func sidePanelInsetsTheControls() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let leading = try #require(coordinator.controlsLeadingConstraint)
        #expect(leading.constant == 0, "precondition: portrait has no panel")

        let inset = MapSidePanelLayout.mapInset
        mapView(sidePanelInset: inset).update(map, coordinator)
        #expect(leading.constant == inset)

        mapView().update(map, coordinator)
        #expect(leading.constant == 0, "and rotating back gives the edge up again")
    }

    @Test("a sheet drag moves the button without an update pass")
    func sheetDragIsObserved() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let constraint = try #require(coordinator.trackingBottomConstraint)
        let spacing: CGFloat = 16

        sheetMetrics.topY = 640
        await settle()

        #expect(
            constraint.constant == 640 - spacing,
            "no `update` call in between"
        )
    }

    @Test("the button fades out across exactly the travel it gives up")
    func trackingButtonFadesAcrossTheTravelItGivesUp() {
        let travel: CGFloat = 300

        #expect(MapView.Coordinator.trackingButtonAlpha(encroachment: -50, over: travel) == 1)
        #expect(MapView.Coordinator.trackingButtonAlpha(encroachment: 0, over: travel) == 1)

        #expect(MapView.Coordinator.trackingButtonAlpha(encroachment: 150, over: travel) == 0.5)

        #expect(MapView.Coordinator.trackingButtonAlpha(encroachment: 300, over: travel) == 0)
        #expect(MapView.Coordinator.trackingButtonAlpha(encroachment: 900, over: travel) == 0)
    }

    @Test("expanding past the middle detent hides the button instead of moving it")
    func trackingButtonStopsAtTheMiddleDetent() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let constraint = try #require(coordinator.trackingBottomConstraint)
        let button = try #require(coordinator.trackingButton)
        let middleRest = map.bounds.height * 0.45

        settle(sheetMetrics, at: middleRest)
        coordinator.applySheetTop(on: map)
        let resting = constraint.constant
        #expect(resting == middleRest - 16)
        #expect(button.alpha == 1)

        for topY in stride(from: middleRest - 20, through: 40, by: -20) {
            sheetMetrics.report(topY: topY, atMiddleDetent: true)
            coordinator.applySheetTop(on: map)
            #expect(
                constraint.constant == resting,
                "the button moved with the sheet at a top of \(topY)"
            )
        }
        #expect(button.alpha == 0)

        sheetMetrics.report(topY: middleRest, atMiddleDetent: true)
        coordinator.applySheetTop(on: map)
        #expect(constraint.constant == resting)
        #expect(button.alpha == 1)
    }

    /// Compared by the views' own frames, because only the tracking button is
    /// placed by a constant: the line stands on it, and the pill on the line.
    @Test("the credit line rides the sheet with the tracking button")
    func attributionRidesTheSheetWithTheButton() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        let pill = try #require(coordinator.photoControls)
        let button = try #require(coordinator.trackingButton)

        settle(sheetMetrics, at: map.bounds.height * 0.45)
        coordinator.applySheetTop(on: map)
        map.setNeedsLayout()
        map.layoutIfNeeded()

        #expect(!credit.isHidden, "there is a line to move")

        for topY in stride(from: map.bounds.height, through: 40, by: -20) {
            sheetMetrics.report(topY: topY, atMiddleDetent: true)
            coordinator.applySheetTop(on: map)
            map.setNeedsLayout()
            map.layoutIfNeeded()
            #expect(
                credit.frame.maxY.isApproximatelyEqual(to: button.frame.maxY, absoluteTolerance: 1),
                "the credit line left the row at a sheet top of \(topY)"
            )
            #expect(
                (credit.frame.minY - pill.frame.maxY).isApproximatelyEqual(
                    to: MapView.creditLineSpacing,
                    absoluteTolerance: 1
                ),
                "the camera pill left the credit line at a sheet top of \(topY)"
            )
            #expect(credit.alpha == button.alpha)
        }
        #expect(button.alpha == 0, "the button did fade, so the drag was real")
        #expect(credit.alpha == 0)
    }

    /// MapKit's own **Legal** link credits the system's map.
    @Test("a source with no credit of ours draws nothing over the map")
    func noCreditLineWithoutASourceOfOurs() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(base: .system(.standard)), coordinator)
        defer { detach(map) }
        let constraint = try #require(coordinator.trackingBottomConstraint)
        let credit = try #require(coordinator.attributionView)
        let spacing: CGFloat = 16

        sheetMetrics.topY = 700
        coordinator.applySheetTop(on: map)

        #expect(credit.isHidden)
        #expect(constraint.constant == 700 - spacing)
    }

    @Test("an unmeasured sheet leaves the button following it")
    func trackingButtonFollowsAnUnmeasuredSheet() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let constraint = try #require(coordinator.trackingBottomConstraint)

        #expect(sheetMetrics.middleRestY == nil)
        sheetMetrics.topY = map.bounds.height * 0.45
        coordinator.applySheetTop(on: map)
        #expect(constraint.constant == map.bounds.height * 0.45 - 16)
    }

    /// A drag reports at display rate, so only a rest leaves a gap between
    /// reports.
    @Test("the sheet's middle detent is learned from where it stops, not guessed")
    func middleDetentIsLearnedFromRest() {
        let metrics = SheetMetrics(clock: clock.read)

        for topY in stride(from: 800.0, through: 400, by: -100) {
            metrics.report(topY: topY, atMiddleDetent: true)
        }
        #expect(metrics.middleRestY == nil, "still moving")

        clock.advance(by: 1)
        metrics.report(topY: 390, atMiddleDetent: true)
        #expect(metrics.middleRestY == 400)

        // A hand pausing mid-drag is not a second resting place.
        clock.advance(by: 1)
        metrics.report(topY: 200, atMiddleDetent: true)
        #expect(metrics.middleRestY == 400)
    }

    /// The sheet can stand at full height with nothing to report. When
    /// something then sends it to its middle detent, the first frame of that
    /// move comes after a long gap with the detent already committed, while
    /// `topY` still holds the full height. Learned as the resting place, that
    /// would frame every camera move into the sliver above it.
    @Test("a height left behind at another detent is not the middle one's")
    func aHeightHeldAtAnotherDetentIsNotLearned() {
        let metrics = SheetMetrics(clock: clock.read)

        // Full height: reported once, then silence.
        metrics.report(topY: 72, atMiddleDetent: false)
        metrics.detentCommitted(toMiddle: true)
        clock.advance(by: 4)

        // The first frame on the way down to the middle detent.
        metrics.report(topY: 96, atMiddleDetent: true)
        #expect(
            metrics.middleRestY == nil,
            "the height it is leaving is not the height it is going to"
        )
        for topY in stride(from: 140.0, through: 400.0, by: 44.0) {
            clock.advance(by: 0.016)
            metrics.report(topY: topY, atMiddleDetent: true)
        }
        clock.advance(by: 0.016)
        metrics.report(topY: 400, atMiddleDetent: true)
        #expect(metrics.middleRestY == nil, "still moving")

        // Only now does it rest there, before the next drag.
        clock.advance(by: 1)
        metrics.report(topY: 390, atMiddleDetent: true)
        #expect(metrics.middleRestY == 400)
    }

    @Test("only the middle detent's resting place is learned")
    func otherDetentsAreNotLearned() {
        let metrics = SheetMetrics(clock: clock.read)

        metrics.report(topY: 800, atMiddleDetent: false)
        clock.advance(by: 1)
        metrics.report(topY: 700, atMiddleDetent: false)
        #expect(metrics.middleRestY == nil)
    }

    /// A rotation moves the resting place.
    @Test("committing to the middle detent re-arms the measurement")
    func settlingAgainRemeasures() {
        let metrics = SheetMetrics(clock: clock.read)

        settle(metrics, at: 400)
        #expect(metrics.middleRestY == 400)

        metrics.detentCommitted(toMiddle: true)
        settle(metrics, at: 300)
        #expect(metrics.middleRestY == 300)
    }

    /// Puts the sheet at rest at the middle detent: reports, then the gap that
    /// only a rest leaves, then one more. The focus-area tests use it too.
    func settle(_ metrics: SheetMetrics, at topY: CGFloat) {
        metrics.report(topY: topY + 40, atMiddleDetent: true)
        metrics.report(topY: topY, atMiddleDetent: true)
        clock.advance(by: 1)
        metrics.report(topY: topY, atMiddleDetent: true)
    }
}
