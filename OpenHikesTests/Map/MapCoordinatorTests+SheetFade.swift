//
//  MapCoordinatorTests+SheetFade.swift
//  OpenHikesTests
//
//  A control that comes up while the sheet is part of the way over the row
//  arrives at the row's opacity, and one that is not up is left alone by the
//  drag. The camera pill's, the 2D button's and the activity capsule's
//  arrivals are in the files about them.
//

#if os(iOS)
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Testing
import UIKit

extension MapCoordinatorTests {
    /// Where the sheet's middle detent rests, down the map's height.
    private static let middleDetentFraction: CGFloat = 0.45

    /// Rests the sheet at the middle detent, then drags it part of the way
    /// over the controls, and answers the opacity the row is at there.
    func dragSheetPartOver(_ map: MKMapView, _ coordinator: MapView.Coordinator) throws -> CGFloat {
        let middleRest = map.bounds.height * Self.middleDetentFraction
        settle(sheetMetrics, at: middleRest)
        sheetMetrics.report(topY: middleRest / 2, atMiddleDetent: true)
        coordinator.applySheetTop(on: map)
        let covered = try #require(coordinator.trackingButton).alpha
        try #require(covered > 0 && covered < 1, "precondition: the sheet is part of the way over the row")
        return covered
    }

    @Test("a maker pill that comes up mid-drag arrives at the sheet's opacity")
    func makerPillArrivesAtTheSheetsFade() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.trailDraftControls)
        let covered = try dragSheetPartOver(map, coordinator)

        trailMaker.setHostScreenPresent(false)
        await settle(until: "the maker pill to appear") { !pill.isHidden }
        #expect(pill.alpha == covered)
    }

    @Test("a draw button that comes up mid-drag arrives at the sheet's opacity")
    func drawButtonArrivesAtTheSheetsFade() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let glass = try #require(coordinator.traceMap.glass)
        let covered = try dragSheetPartOver(map, coordinator)

        trailMaker.setEditing(true)
        await settle(until: "the draw button to appear") { !glass.isHidden }
        #expect(glass.alpha == covered)
    }

    @Test("a junction warnings button that comes up mid-drag arrives at the sheet's opacity")
    func junctionButtonArrivesAtTheSheetsFade() async throws {
        let container = try Fixture.modelContainer()
        let walk = TrailWalkSession(context: container.mainContext, clock: clock.read)
        var view = mapView()
        view.junctionGuide = JunctionGuide(
            walk: walk,
            graph: nil,
            defaults: try #require(UserDefaults(suiteName: "SheetFade-\(UUID().uuidString)")),
            feed: HeldJunctionFeed(),
            voice: HeardJunctionVoice()
        )
        let coordinator = MapView.Coordinator()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        let glass = try #require(coordinator.junctionButton.glass)
        let covered = try dragSheetPartOver(map, coordinator)

        let hike = Fixture.hike(in: container.mainContext, route: Fixture.outAndBackRoute)
        try #require(walk.start(hike: hike, profile: RouteProfile(route: hike.route)))
        await settle(until: "the junction warnings button to appear") { !glass.isHidden }
        #expect(glass.alpha == covered)
    }

    /// The card itself is TipKit's, which no suite builds, so a plain view
    /// stands in for one already up.
    @Test("the pill's tip card takes the sheet's opacity, and the area search's keeps its own")
    func tipCardsTakeTheSheetsFade() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let card = UIView()
        map.addSubview(card)
        coordinator.tipCards.card = card
        let abovePill = MapTipPlacement.abovePill(tipID: RecordHikeTip.tipID)

        coordinator.tipCards.shown = .underAreaSearch
        let covered = try dragSheetPartOver(map, coordinator)
        #expect(card.alpha == 1)
        #expect(coordinator.tipCardRestingAlpha(at: .underAreaSearch) == 1)
        // A layer keeps its opacity in single precision, and this is the number
        // before it goes in.
        #expect(coordinator.tipCardRestingAlpha(at: abovePill).isApproximatelyEqual(
            to: covered,
            absoluteTolerance: 1e-6
        ))

        coordinator.tipCards.shown = abovePill
        coordinator.applySheetTop(on: map)
        #expect(card.alpha == covered)
    }

    @Test("a drag leaves the controls that are not up as they are")
    func aDragBringsNothingUp() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let withdrawn: [UIView?] = [
            coordinator.flattenButton,
            coordinator.photoControls,
            coordinator.trailDraftControls,
            coordinator.junctionButton.glass,
            coordinator.traceMap.glass,
        ]

        let covered = try dragSheetPartOver(map, coordinator)
        #expect(coordinator.attributionView?.alpha == covered, "the credit line is always up")
        for view in withdrawn {
            let control = try #require(view)
            #expect(control.alpha == 0)
            #expect(control.isHidden)
        }
    }
}
#endif
