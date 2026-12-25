//
//  MapCoordinatorTests+TrailingBarColumn.swift
//  OpenHikesTests
//
//  Where the pill on the trailing edge stands once the system keeps a column
//  for it beyond the safe area, as a closed iPhone Duo does: in the column,
//  with the 2D button over it, level with the row across the map, and under
//  the status items at the column's top.
//
//  No simulator the gates run on has such a column, and a map here has no
//  window to ask. So the column is handed to the pill's placement as the
//  coordinator hands it over, with the figures the cover display answered —
//  see `TrailingBarColumnTests` for which windows have one.
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing
#if canImport(UIKit)
import UIKit
#endif

#if os(iOS)
extension MapCoordinatorTests {
    /// The cover display of a closed iPhone Duo.
    private static let coverWidth: CGFloat = 466
    private static let coverHeight: CGFloat = 678
    /// Where the sheet's middle detent rests on it, measured.
    private static let coverMiddleDetent: CGFloat = 321
    private static let rowSpacing: CGFloat = 16
    /// A sheet dragged nearly to the top of the map.
    private static let nearTheTop: CGFloat = 8

    /// A map the size of the cover display, with the pill in its column.
    ///
    /// Sized first: a map that changes height asks the system for its column
    /// again, and a map with no window has none.
    private func coverMap(_ coordinator: MapView.Coordinator) throws -> (map: MKMapView, column: TrailingBarColumn) {
        let map = makeMap(mapView(), coordinator)
        map.frame = CGRect(x: 0, y: 0, width: Self.coverWidth, height: Self.coverHeight)
        map.layoutIfNeeded()
        let column = try #require(TrailingBarColumnTests.closedDuo.column)
        coordinator.trackingPillPlacement?.stand(in: column)
        layOut(map)
        return (map, column)
    }

    @Test("the pill stands in the column the system keeps beyond the safe area, and leaves it again")
    func trackingPillStandsInTheTrailingColumn() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.trackingButton)
        let inSafeArea = map.safeAreaLayoutGuide.layoutFrame.maxX - MapView.controlInset
        #expect(pill.frame.maxX == inSafeArea)

        let column = try #require(TrailingBarColumnTests.closedDuo.column)
        coordinator.trackingPillPlacement?.stand(in: column)
        layOut(map)
        #expect(pill.frame.maxX == map.bounds.maxX - column.trailingInset)
        #expect(pill.frame.width == MapGlassPill.controlSize, "moved, not stretched between two edges")

        // A Duo unfolding: the inner display keeps no column.
        coordinator.trackingPillPlacement?.stand(in: nil)
        layOut(map)
        #expect(pill.frame.maxX == inSafeArea)
    }

    @Test("the 2D button stands over the pill in the column")
    func flattenButtonFollowsThePillIntoTheColumn() throws {
        let coordinator = MapView.Coordinator()
        let (map, column) = try coverMap(coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.trackingButton)
        let flatten = try #require(coordinator.flattenButton)
        #expect(flatten.frame.maxX == map.bounds.maxX - column.trailingInset)
        #expect(flatten.frame.maxY < pill.frame.minY)
    }

    /// One row across the map, by the owner's decision: at the cover display's
    /// middle detent the pill stands 16 points over the sheet as the credit
    /// line opposite does, and the 2D button on it is left close under the
    /// status items — see `MapTrailingBarColumn.swift`.
    @Test("in the column the pill keeps the row's height at the middle detent")
    func trackingPillKeepsTheRowInTheColumn() throws {
        let coordinator = MapView.Coordinator()
        let (map, _) = try coverMap(coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.trackingButton)
        let credit = try #require(coordinator.attributionView)

        sheetMetrics.topY = Self.coverMiddleDetent
        coordinator.applySheetTop(on: map)
        layOut(map)
        #expect(pill.frame.maxY == Self.coverMiddleDetent - Self.rowSpacing)
        #expect(credit.frame.maxY == pill.frame.maxY)
    }

    /// In a window, the only place a map is given a safe area.
    @Test("a credit wraps inside the safe area while the pill stands in the column")
    func creditStaysInTheSafeAreaBesideTheColumn() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let controller = UIViewController()
        controller.view = map
        controller.additionalSafeAreaInsets.right = TrailingBarColumnTests.closedDuo.safeAreaTrailing
        let window = try HostedWindow(
            controller: controller,
            size: CGSize(width: Self.coverWidth, height: Self.coverHeight)
        )
        defer { window.dismiss() }
        coordinator.trackingPillPlacement?.stand(in: TrailingBarColumnTests.closedDuo.column)
        let credit = try #require(coordinator.attributionView)
        // One word, broken wherever the row ends, so that it fills its room.
        let endless = String(repeating: "m", count: 200)
        credit.update(with: TileAttribution([.init(title: endless, prefix: "©", url: URL(filePath: "/"))]))
        layOut(map)

        let safe = map.safeAreaLayoutGuide.layoutFrame
        try #require(safe.maxX == Self.coverWidth - TrailingBarColumnTests.closedDuo.safeAreaTrailing)
        #expect(credit.frame.maxX <= safe.maxX - MapView.controlInset)
        #expect(try #require(coordinator.trackingButton).frame.minX > safe.maxX)
    }

    /// The cover display gives the map no top inset, and its status items
    /// stand at the top of the column. So a sheet carried to the top leaves
    /// the row under the column's top, where on any other display it leaves
    /// it under the map's own inset.
    @Test("in the column the row stops under the status items, as one row")
    func rowStopsUnderTheColumnTop() throws {
        let coordinator = MapView.Coordinator()
        let (map, column) = try coverMap(coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        let pill = try #require(coordinator.trackingButton)

        sheetMetrics.topY = Self.nearTheTop
        coordinator.applySheetTop(on: map)
        layOut(map)
        #expect(pill.frame.minY == column.topInset + Self.rowSpacing)
        #expect(credit.frame.maxY == pill.frame.maxY)

        // Unfolded, there is no column and the map's own inset is the limit.
        coordinator.trackingPillPlacement?.stand(in: nil)
        coordinator.applySheetTop(on: map)
        layOut(map)
        #expect(pill.frame.minY == map.safeAreaInsets.top + Self.rowSpacing)
    }
}
#endif
