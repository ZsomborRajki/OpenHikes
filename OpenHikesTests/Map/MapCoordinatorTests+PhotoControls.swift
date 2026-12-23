//
//  MapCoordinatorTests+PhotoControls.swift
//  OpenHikesTests
//
//  The camera pill sits opposite the "my location" button, a credit line's
//  height above it, and has to share its travel and its opacity at every sheet
//  position. Where it sits against the credit line is in
//  `MapCoordinatorTests+Attribution.swift`.
//
//  Nothing here registers the observation by hand: `makeMapView` does it once,
//  after the pill exists.
//

import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

extension MapCoordinatorTests {
    @Test("the camera pill rides the sheet exactly as the tracking button does")
    func photoControlsTrackTheTrackingButton() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let tracking = try #require(coordinator.trackingButton)
        let pill = try #require(coordinator.photoControls)
        map.layoutIfNeeded()

        // Every detent a sheet can rest at, and the range above the middle one
        // where the tracking button stops climbing. The offset is the credit
        // line's height plus its gap.
        var offsets: Set<CGFloat> = []
        for topY in stride(from: 120.0, through: map.bounds.height, by: 20) {
            sheetMetrics.topY = topY
            coordinator.applySheetTop(on: map)
            map.setNeedsLayout()
            map.layoutIfNeeded()
            offsets.insert((tracking.frame.maxY - pill.frame.maxY).rounded())
        }
        #expect(offsets.count == 1, "the pill drifted away from the tracking button")
        #endif
    }

    @Test("the camera pill fades with the sheet exactly as the button does")
    func photoControlsShareTheFade() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let button = try #require(coordinator.trackingButton)
        let controls = try #require(coordinator.photoControls)
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        // The pill is drawn only while a screen offers it, so without one
        // there is no fade to compare.
        photoCapture.attach(to: hike) { _ in nil }
        await settleDelegateHop(until: "the camera pill to appear") {
            !controls.isHidden
        }

        let middleRest = map.bounds.height * 0.45
        settleSheet(at: middleRest)
        coordinator.applySheetTop(on: map)
        #expect(controls.alpha == button.alpha)
        #expect(controls.alpha == 1)

        for topY in stride(from: middleRest - 20, through: 40, by: -20) {
            sheetMetrics.report(topY: topY, atMiddleDetent: true)
            coordinator.applySheetTop(on: map)
            #expect(
                controls.alpha == button.alpha,
                "the pill and the button faded differently at a top of \(topY)"
            )
        }
        #expect(controls.alpha == 0)
        #endif
    }

    @Test("there is no camera pill until a screen offers one")
    func photoControlsHiddenWithoutASubject() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let controls = try #require(coordinator.photoControls)

        // Hidden as well as transparent: it sits over a map the user pans.
        #expect(controls.isHidden)
        #expect(controls.alpha == 0)
        #endif
    }

    /// A restored selection or a widget's link can push the hike's screen in
    /// the launch that builds the map. So the first visibility pass has to
    /// come after the pill is added, or it stays hidden until availability
    /// next changes.
    @Test("a pill already on offer when the map is built is visible at once")
    func photoControlsVisibleOnFirstBuild() throws {
        #if os(iOS)
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        photoCapture.attach(to: hike) { _ in nil }

        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let controls = try #require(coordinator.photoControls)

        // Asserted at once: no change of availability follows the build to
        // correct it.
        #expect(!controls.isHidden)
        #expect(controls.alpha == 1)
        #endif
    }

    @Test("the pill arrives when a screen attaches and goes when it leaves")
    func photoControlsFollowTheSubject() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let controls = try #require(coordinator.photoControls)
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        let token = photoCapture.attach(to: hike) { _ in nil }
        await settleDelegateHop(until: "the camera pill to appear") {
            !controls.isHidden
        }
        #expect(controls.alpha == 1)

        // The alpha and not `isHidden`: the fade sets the model value at once
        // and hides the view only when the animation finishes.
        photoCapture.detach(token: token)
        await settleDelegateHop(until: "the camera pill to fade out") {
            controls.alpha == 0
        }
        #expect(controls.alpha == 0)
        #endif
    }

    /// The two photo buttons stay put whether *Add Place* is offered or not,
    /// because the pill is pinned at its bottom edge.
    @Test("the pill is a column, and Add Place joins it only for a hike's own screen")
    func photoControlsStackAddPlaceOnTop() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let controls = try #require(coordinator.photoControls)
        let addPlace = try #require(controls.addPlaceButton)
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        // A screen offering photographs only: a place's own, or a recording.
        let photosOnly = photoCapture.attach(to: hike) { _ in nil }
        await settleDelegateHop(until: "the camera pill to appear") { !controls.isHidden }
        #expect(addPlace.isHidden)
        map.layoutIfNeeded()
        let twoTall = controls.frame
        #expect(twoTall.height > twoTall.width, "the photo buttons are stacked, not side by side")

        // A hike's screen, which also says where a place would go.
        let detail = photoCapture.attach(to: hike, placeAnchor: { nil }, anchor: { _ in nil })
        photoCapture.detach(token: photosOnly)
        await settleDelegateHop(until: "Add Place to join the pill") { !addPlace.isHidden }
        map.layoutIfNeeded()
        #expect(controls.frame.width == twoTall.width)
        #expect(controls.frame.height > twoTall.height)
        #expect(
            controls.frame.maxY.isApproximatelyEqual(to: twoTall.maxY, absoluteTolerance: 1),
            "the pill grew upward from its pinned edge"
        )

        let order = Self.buttons(in: controls)
            .sorted { $0.convert($0.bounds, to: controls).midY < $1.convert($1.bounds, to: controls).midY }
            .map { $0.accessibilityIdentifier ?? "" }
        #expect(order == ["map-add-place-button", "map-camera-button", "map-photo-library-button"])

        photoCapture.detach(token: detail)
        await settleDelegateHop(until: "the camera pill to fade out") { controls.alpha == 0 }
        #endif
    }

    #if os(iOS)
    private static func buttons(in view: UIView) -> [UIButton] {
        view.subviews.flatMap { subview -> [UIButton] in
            if let button = subview as? UIButton { return [button] }
            return buttons(in: subview)
        }
    }
    #endif

    @Test("a pill brought back mid-drag returns to the sheet's opacity")
    func photoControlsRestoreTheSheetsFade() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let button = try #require(coordinator.trackingButton)
        let controls = try #require(coordinator.photoControls)
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        // The sheet is already partway over the controls when the screen that
        // offers the pill appears. At full opacity the pill would show solid
        // behind the sheet's edge.
        let middleRest = map.bounds.height * 0.45
        settleSheet(at: middleRest)
        sheetMetrics.report(topY: middleRest * 0.5, atMiddleDetent: true)
        coordinator.applySheetTop(on: map)
        #expect(button.alpha > 0)
        #expect(button.alpha < 1)

        photoCapture.attach(to: hike) { _ in nil }
        await settleDelegateHop(until: "the camera pill to come back") {
            !controls.isHidden
        }

        #expect(controls.alpha == button.alpha)
        #expect(controls.alpha < 1)
        #endif
    }

    /// `isHidden` is set only once the fade has landed, so interaction has to
    /// be switched off outside the animation. Otherwise a tap on the way out
    /// opens a picker for a screen that is gone by the time a photo is chosen.
    @Test("a pill on its way out stops answering taps")
    func photoControlsStopAnsweringTapsImmediately() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let controls = try #require(coordinator.photoControls)
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        let token = photoCapture.attach(to: hike) { _ in nil }
        await settleDelegateHop(until: "the camera pill to take taps") {
            controls.isUserInteractionEnabled
        }

        photoCapture.detach(token: token)
        await settleDelegateHop(until: "the camera pill to stop taking taps") {
            !controls.isUserInteractionEnabled
        }

        #expect(!controls.isUserInteractionEnabled)
        #endif
    }

    /// Puts the sheet at rest at the middle detent: reports, a gap, then one
    /// more.
    private func settleSheet(at topY: CGFloat) {
        sheetMetrics.report(topY: topY + 40, atMiddleDetent: true)
        sheetMetrics.report(topY: topY, atMiddleDetent: true)
        clock.advance(by: 1)
        sheetMetrics.report(topY: topY, atMiddleDetent: true)
    }
}
