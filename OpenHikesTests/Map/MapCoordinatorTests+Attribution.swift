//
//  MapCoordinatorTests+Attribution.swift
//  OpenHikesTests
//
//  Where the credit line ends up: on the leading edge at the camera pill's
//  inset, its bottom on the row the sheet drives
//  (`MapCoordinatorTests+SheetInsets.swift` holds that across a drag), with
//  the camera pill a fixed gap above it. That gap is measured from the line's
//  own frame, so a credit that wraps moves the pill with it.
//
//  Test maps are 390x844 with no window, so `safeAreaInsets` is zero all
//  round.
//

import Foundation
import MapKit
@testable import OpenHikes
import RealModule
import Testing

extension MapCoordinatorTests {
    /// The move itself: the line is down on the sheet's edge with the
    /// controls, not up at the top of the map with the compass.
    @Test("the credit line rides the sheet beside the tracking button")
    func attributionSitsOnTheControlRow() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        let button = try #require(coordinator.trackingButton)
        let sheetTop = map.bounds.height * 0.45
        sheetMetrics.topY = sheetTop
        coordinator.applySheetTop(on: map)
        layOut(map)

        #expect(!credit.isHidden, "there is a line to place")
        #expect(credit.frame.maxY < sheetTop, "the line is above the sheet's edge")
        #expect(sheetTop - credit.frame.maxY < 24, "and it is on that edge, not adrift of it")
        #expect(
            credit.frame.maxY.isApproximatelyEqual(to: button.frame.maxY, absoluteTolerance: 1),
            "the line and the tracking button are one row"
        )
        #endif
    }

    /// Left-aligned with the camera pill above it, and at the control inset
    /// rather than the map's own edge: in landscape the map's edge is under
    /// the notch and behind the side panel, and a credit the reader cannot see
    /// is not a credit.
    @Test("the credit line lines up with the camera pill")
    func attributionAlignsWithTheCameraPill() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        let pill = try #require(coordinator.photoControls)
        layOut(map)

        #expect(credit.frame.minX == pill.frame.minX)
        #expect(credit.frame.minX > map.safeAreaInsets.left)
        #endif
    }

    /// The pill is above the line, close enough to read as one stack. Both
    /// halves matter: *above*, which is the order, and the gap, which is what
    /// keeps it from reading as two unrelated pieces of chrome.
    @Test("the camera pill sits just above the credit line")
    func cameraPillSitsAboveTheCreditLine() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        let pill = try #require(coordinator.photoControls)
        layOut(map)

        #expect(
            (credit.frame.minY - pill.frame.maxY).isApproximatelyEqual(
                to: MapView.creditLineSpacing,
                absoluteTolerance: 1
            ),
            "the pill is not sitting on the credit line"
        )
        #endif
    }

    /// A credit that wraps has to push the pill up rather than draw underneath
    /// it. Nothing recomputes anything to make that happen — the pill hangs
    /// off the line's top edge — and this is what would catch a later change
    /// back to an arithmetic offset.
    ///
    /// Wrapped by narrowing the map rather than by a longer credit, because
    /// the longest one any provider here asks for still fits on one row at
    /// phone width. What is being tested is the height changing at all.
    @Test("a credit that wraps takes the camera pill up with it")
    func cameraPillFollowsAWrappedCreditLine() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        let pill = try #require(coordinator.photoControls)
        credit.update(with: TileProvider.openHikesTerrain.attribution)
        layOut(map)
        let oneRow = credit.frame.height
        let pillAboveOneRow = pill.frame.maxY

        map.frame = CGRect(x: 0, y: 0, width: 200, height: map.bounds.height)
        layOut(map)

        #expect(credit.frame.height > oneRow, "the credit did not wrap")
        #expect(pill.frame.maxY < pillAboveOneRow, "the pill stayed where the shorter line was")
        #expect(
            (credit.frame.minY - pill.frame.maxY).isApproximatelyEqual(
                to: MapView.creditLineSpacing,
                absoluteTolerance: 1
            )
        )
        #endif
    }

    /// The system base map draws no line of ours, and the pill must not be
    /// left hanging over the space one would have taken: a hidden view is
    /// still laid out, so this is the case the second constraint exists for.
    @Test("with nothing to credit the camera pill takes the line's place")
    func cameraPillClosesTheGapWithoutACreditLine() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(base: .system(.standard)), coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        let pill = try #require(coordinator.photoControls)
        let button = try #require(coordinator.trackingButton)
        sheetMetrics.topY = map.bounds.height * 0.45
        coordinator.applySheetTop(on: map)
        layOut(map)

        #expect(credit.isHidden)
        #expect(
            pill.frame.maxY.isApproximatelyEqual(to: button.frame.maxY, absoluteTolerance: 1),
            "without a line to clear, the pill is level with the tracking button"
        )
        #endif
    }

    /// A map is chosen while the map screen is up, so the line arrives over
    /// controls already in place.
    @Test("selecting a credited source makes room for the line again")
    func cameraPillMakesRoomWhenACreditArrives() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let view = mapView(base: .system(.standard))
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        let pill = try #require(coordinator.photoControls)
        // Applied before and after, so the only thing that moves the pill
        // between the two readings is the line appearing.
        coordinator.applySheetTop(on: map)
        layOut(map)
        let withoutCredit = pill.frame.maxY

        mapView().update(map, coordinator)
        layOut(map)

        #expect(!credit.isHidden)
        #expect(pill.frame.maxY < withoutCredit, "the pill did not make room for the line")
        #expect(
            (credit.frame.minY - pill.frame.maxY).isApproximatelyEqual(
                to: MapView.creditLineSpacing,
                absoluteTolerance: 1
            )
        )
        #endif
    }

    /// A credit is as wide as the parties it names, and one provider names
    /// three. The ceiling is what makes a long one wrap inside the map rather
    /// than run off its trailing edge.
    @Test("a long credit wraps inside the map rather than overflowing it")
    func aLongCreditStaysInsideTheMap() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        credit.update(with: TileProvider.openHikesTerrain.attribution)
        layOut(map)

        #expect(credit.frame.maxX <= map.bounds.width - map.safeAreaInsets.right)
        #endif
    }

    #if os(iOS)
    // swiftlint:disable no_magic_numbers
    /// Phones whose longest credit reaches the pill at the largest text size.
    nonisolated struct LargestCreditMap: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let size: CGSize
        var insets = UIEdgeInsets.zero

        var isBesideAPanel: Bool { size.width > size.height }

        static let all = [
            Self(testDescription: "iPhone SE", size: CGSize(width: 375, height: 667)),
            Self(testDescription: "iPhone SE on its side", size: CGSize(width: 667, height: 375)),
            Self(testDescription: "the same in Display Zoom", size: CGSize(width: 568, height: 320)),
            Self(testDescription: "island on the left", size: proOnItsSide, insets: island(left: 62)),
            Self(testDescription: "island on the right", size: proOnItsSide, insets: island(right: 62)),
        ]
        private static let proOnItsSide = CGSize(width: 874, height: 402)

        private static func island(left: CGFloat = 0, right: CGFloat = 0) -> UIEdgeInsets {
            UIEdgeInsets(top: 0, left: left, bottom: 0, right: right)
        }
    }
    // swiftlint:enable no_magic_numbers

    @Test(
        "at the largest text size the whole credit stands on the map, clear of the pill and under the leading buttons",
        arguments: LargestCreditMap.all
    )
    func largestCreditEndsBeforeThePill(shape: LargestCreditMap) throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(sidePanelInset: shape.isBesideAPanel ? MapSidePanelLayout.mapInset : 0)
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        let window = try host(map, size: shape.size, insets: shape.insets)
        defer { window.dismiss() }
        view.update(map, coordinator)
        let credit = try #require(coordinator.attributionView)
        let pill = try #require(coordinator.trackingButton)
        let leadingPill = try #require(coordinator.trailDraftControls)
        credit.update(with: TileProvider.openHikesTerrain.attribution)
        setTextSize(.accessibilityExtraExtraExtraLarge, on: map)
        try #require(map.bounds.size == shape.size)

        #expect(credit.frame.maxX <= pill.frame.minX - MapView.creditLineTrailingGap)
        for button in [0.25, 0.75] {
            let middle = CGPoint(x: pill.frame.midX, y: pill.frame.minY + pill.frame.height * button)
            #expect(map.hitTest(middle, with: nil)?.isDescendant(of: pill) == true)
        }
        let whole = credit.systemLayoutSizeFitting(
            CGSize(width: credit.frame.width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        #expect(credit.frame.height.isApproximatelyEqual(to: whole.height, absoluteTolerance: 1), "nothing is cut")
        #expect(credit.frame.maxY.isApproximatelyEqual(to: pill.frame.maxY, absoluteTolerance: 1))
        #expect(
            (credit.frame.minY - leadingPill.frame.maxY).isApproximatelyEqual(
                to: MapView.creditLineSpacing,
                absoluteTolerance: 1
            )
        )
        #expect(leadingPill.frame.minY >= map.safeAreaInsets.top, "what stands on the credit stays on the map")
    }
    #endif

    /// An iPhone SE on its side, and a phone in Display Zoom.
    @Test(
        "at the usual text size the longest credit takes one row on the narrowest maps",
        arguments: [false, true]
    )
    func usualCreditTakesOneRow(besideAPanel: Bool) throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = besideAPanel
            ? makeMap(coordinator, size: CGSize(width: 667, height: 375), panel: MapSidePanelLayout.mapInset)
            : makeMap(coordinator, size: CGSize(width: 320, height: 693))
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        setTextSize(.large, on: map)
        let oneRow = credit.frame.height
        credit.update(with: TileProvider.openHikesTerrain.attribution)
        layOut(map)

        #expect(credit.frame.height.isApproximatelyEqual(to: oneRow, absoluteTolerance: 1))
        #endif
    }

    #if os(iOS)
    private func makeMap(_ coordinator: MapView.Coordinator, size: CGSize, panel: CGFloat = 0) -> MKMapView {
        let view = mapView(sidePanelInset: panel)
        let map = makeMap(view, coordinator)
        map.frame.size = size
        view.update(map, coordinator)
        layOut(map)
        return map
    }

    /// Puts the map in a window, the only place it is given a safe area. A map in
    /// a window draws, so its tiles come from a sandbox and not the app's cache.
    func host(_ map: MKMapView, size: CGSize, insets: UIEdgeInsets) throws -> HostedWindow {
        let sandbox = TileSandbox(reachable: false)
        let tiles = TileOverlay(providerID: Self.osm.id, cache: sandbox.cache, autoSaveStore: sandbox.store)
        tiles.canReplaceMapContent = true
        map.removeOverlays(map.overlays)
        map.addOverlay(tiles, level: .aboveLabels)
        let controller = UIViewController()
        controller.additionalSafeAreaInsets = insets
        // UIKit resizes a window matching the screen’s rotated bounds back
        // to the scene’s orientation. Give the window one extra point and
        // keep the map itself at the size under test.
        let windowSize = CGSize(width: size.width, height: size.height + 1)
        let host = try HostedWindow(controller: controller, size: windowSize)
        map.frame = CGRect(origin: .zero, size: size)
        controller.view.addSubview(map)
        host.render()
        return host
    }

    /// Laid out twice: the first pass says how wide the credit's row is, which
    /// decides how large its text may be.
    private func setTextSize(_ size: UIContentSizeCategory, on map: MKMapView) {
        map.traitOverrides.preferredContentSizeCategory = size
        map.updateTraitsIfNeeded()
        layOut(map)
        layOut(map)
    }
    #endif

    /// Lays the map out from scratch.
    ///
    /// `layoutIfNeeded` alone is not enough here: writing a constraint's
    /// constant marks the map as needing its constraints updated rather than
    /// as needing layout, and a map with no window has nothing else coming
    /// along to lay it out. The app's own passes are what stand in for this.
    func layOut(_ map: MKMapView) {
        map.setNeedsLayout()
        map.layoutIfNeeded()
    }
}
