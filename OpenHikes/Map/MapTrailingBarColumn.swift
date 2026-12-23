//
//  MapTrailingBarColumn.swift
//  OpenHikes
//
//  Where the pill on the map's trailing edge stands on a closed iPhone Duo: in
//  the column the system keeps out of the safe area down that edge, for bars,
//  as the one in Maps does.
//
//  The rule: where UIKit would put a bar on the trailing edge
//  (`bar(onEdge:extent:)`) wholly beyond the safe area, the pill stands where
//  the bar would. Everywhere else it keeps the inset it shares with the map's
//  other controls. Nothing here asks which device it is on. Measured on iOS
//  27.2, only a closed Duo held upright has such a column: the safe area ends
//  84 points in from the edge, and the bar 26.
//
//  The column starts under the status items, and the map's own top inset is
//  nothing on that display, so the column's top is what the row stops under
//  when the sheet is carried past it.
//
//  The row stays one height across the map, by the owner's decision, although
//  at the middle detent the 2D button comes to rest just under the status items
//  there. The 2D button moves with the pill, which it is constrained to.

#if os(iOS)
import MapKit
import UIKit

/// The column the system keeps beyond the safe area, down the trailing edge,
/// for a bar.
nonisolated struct TrailingBarColumn: Equatable, Sendable {
    /// How far in from the trailing edge a bar in the column ends.
    let trailingInset: CGFloat
    /// Where the column starts, under what the system stands at its top.
    let topInset: CGFloat

    /// The column for a bar `extent` wide, or `nil` unless the bar would stand
    /// wholly beyond the safe area.
    init?(bar: NSDirectionalEdgeInsets, safeArea: NSDirectionalEdgeInsets, extent: CGFloat) {
        guard extent > 0, bar.trailing >= 0, bar.trailing + extent <= safeArea.trailing else {
            return nil
        }
        trailingInset = bar.trailing
        topInset = max(0, bar.top)
    }

    /// The column `view` has now, for a bar `extent` wide, or `nil` before iOS
    /// 27.1.
    ///
    /// The release is asked about here and the regions in a function of their own,
    /// because a function can look up the types it uses as it is entered, and iOS
    /// 18 lacks the layout region: see *The Mac* in `AGENTS.md`.
    @MainActor
    static func current(in view: UIView, extent: CGFloat) -> Self? {
        #if canImport(SwiftUI, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            return measured(in: view, extent: extent)
        }
        #endif
        return nil
    }

    #if canImport(SwiftUI, _version: 8.0.85)
    @available(iOS 27.1, *)
    @MainActor
    private static func measured(in view: UIView, extent: CGFloat) -> Self? {
        Self(
            bar: view.directionalEdgeInsets(
                for: .bar(onEdge: NSDirectionalRectEdge.trailing, extent: extent)
            ),
            safeArea: view.directionalEdgeInsets(for: .safeArea()),
            extent: extent
        )
    }
    #endif
}

/// The pill's two places across the map, exactly one of them active.
struct TrackingPillPlacement {
    private let inSafeArea: NSLayoutConstraint
    private let inColumn: NSLayoutConstraint
    private(set) var column: TrailingBarColumn?

    init(of pill: UIView, on mapView: MKMapView, alignedTo guide: UILayoutGuide) {
        inSafeArea = pill.trailingAnchor.constraint(
            equalTo: guide.trailingAnchor,
            constant: -MapView.controlInset
        )
        inColumn = pill.trailingAnchor.constraint(equalTo: mapView.trailingAnchor)
        inSafeArea.isActive = true
    }

    /// Stands the pill in `column`, or against the safe area where there is none.
    /// Writes nothing unless the column changed, because a constraint write
    /// requests layout, and this is asked on every pass that measures the map.
    mutating func stand(in column: TrailingBarColumn?) {
        guard column != self.column else { return }
        self.column = column
        guard let column else {
            inColumn.isActive = false
            inSafeArea.isActive = true
            return
        }
        inSafeArea.isActive = false
        inColumn.constant = -column.trailingInset
        inColumn.isActive = true
    }
}
#endif
