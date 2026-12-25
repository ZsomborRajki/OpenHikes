//
//  MapCoordinator+LeadingColumn.swift
//  OpenHikes
//
//  The column on the map's leading edge: the credit line at its foot, and over
//  it whatever is up, each view on the next one down.
//

#if os(iOS)
import MapKit
import UIKit

extension MapView {
    /// The gap between two views of the column, wide enough that a thumb
    /// reaching for the record button does not land on a credit.
    static let creditLineSpacing: CGFloat = 8

    /// Puts `view` at the leading edge, withdrawn until its first visibility
    /// pass. ``Coordinator/applyLeadingColumn()`` stands it up.
    func addToLeadingColumn(_ view: UIView, on mapView: MKMapView, alignedTo guide: UILayoutGuide) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isHidden = true
        view.alpha = 0
        mapView.addSubview(view)
        view.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: Self.controlInset).isActive = true
    }
}

extension MapView.Coordinator {
    /// What stands over the credit line, from the bottom up, and whether it is
    /// up. The views of one row take turns in it.
    var leadingColumn: [[(view: UIView?, isUp: Bool)]] {
        [
            [(activityCapsule.host, activityCapsule.isUp)],
            [
                (photoControls, photoCaptureController?.isAvailable == true),
                (trailDraftControls, trailDraftController?.isAvailable == true),
                (traceMap.glass, trailDraftController?.isEditing == true),
            ],
            [(junctionButton.glass, junctionButton.guide?.isOffered == true)],
        ]
    }

    /// Stands each row on the next one down that is up. Asked whenever a view of
    /// the column comes up or goes, the credit line included.
    ///
    /// A hidden view is placed too, or it would come up somewhere else and
    /// slide in. One on its way out fades in place even if its support moves.
    func applyLeadingColumn() {
        var below: UIView? = attributionView?.isHidden == false ? attributionView : nil
        for row in leadingColumn {
            for case let (view?, isUp) in row {
                if isUp || view.isHidden {
                    stand(view, on: below)
                } else if let map = view.superview {
                    // When a walk ends the pill steps down under the fading junction button.
                    pin(view, to: map) {
                        view.bottomAnchor.constraint(equalTo: map.topAnchor, constant: view.frame.maxY)
                    }
                }
            }
            below = row.compactMap { $0.isUp ? $0.view : nil }.first ?? below
        }
    }

    /// Stands `view` on `below`, or, with nothing below, level with the tracking
    /// pill, as the credit line is: a hidden line still takes its room.
    ///
    /// Writes nothing where it stands there already, because a constraint write
    /// lays the map out, and every tile-source pass asks.
    private func stand(_ view: UIView, on below: UIView?) {
        guard let support = below ?? trackingButton else { return }
        pin(view, to: support) {
            below == nil
                ? view.bottomAnchor.constraint(equalTo: support.bottomAnchor)
                : view.bottomAnchor.constraint(equalTo: support.topAnchor, constant: -MapView.creditLineSpacing)
        }
    }

    private func pin(_ view: UIView, to support: UIView, make: () -> NSLayoutConstraint) {
        let key = ObjectIdentifier(view)
        guard leadingColumnFeet[key]?.secondItem !== support else { return }
        leadingColumnFeet[key]?.isActive = false
        let foot = make()
        foot.isActive = true
        leadingColumnFeet[key] = foot
    }
}
#endif
