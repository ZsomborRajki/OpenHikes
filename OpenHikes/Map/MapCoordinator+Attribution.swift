//
//  MapCoordinator+Attribution.swift
//  OpenHikes
//
//  Closing the gap the credit line leaves at the foot of the leading column
//  when there is nothing to credit, which Auto Layout cannot do on its own: a
//  hidden view still takes part in layout. The system base map hides the line,
//  because MapKit draws its own **Legal** link.
//
//  So whatever stands on the line has one constraint for each case, and this
//  is where exactly one of them is on. The rest of that column is constraints:
//  a credit that wraps or grows moves what stands on it by itself.
//

import MapKit
#if canImport(UIKit)
import UIKit
#endif

#if os(iOS)
/// One view's ways of standing at the foot of the leading column: a fixed gap
/// above the credit line, flush with where the line's bottom would be when no
/// line is drawn, or, while the activity capsule is up, a fixed gap above the
/// capsule. One set a view, because a constraint belongs to one view. The
/// capsule's own has no third.
struct CreditLineClearance {
    let above: NSLayoutConstraint
    let flush: NSLayoutConstraint
    var onCapsule: NSLayoutConstraint?

    /// Turns on whichever of the three is called for.
    func apply(flush wantsFlush: Bool, onCapsule standsOnCapsule: Bool = false) {
        let wanted = if standsOnCapsule, let onCapsule { onCapsule } else { wantsFlush ? flush : above }
        guard !wanted.isActive else { return }
        deactivate()
        NSLayoutConstraint.activate([wanted])
    }

    /// Turns all of them off, for a view standing on something else.
    func deactivate() {
        NSLayoutConstraint.deactivate([above, flush] + [onCapsule].compactMap(\.self))
    }
}

extension MapView {
    /// Puts a glyph pill in the slot directly above the credit line, withdrawn
    /// until its first visibility pass, and hands back what picks between the
    /// line's cases, or `nil` before there is a credit line. One place for every
    /// pill in that slot, because they take turns in it.
    func placeInCreditLineSlot(
        _ pill: UIView,
        on mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide
    ) -> CreditLineClearance? {
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.isHidden = true
        pill.alpha = 0
        mapView.addSubview(pill)

        guard let attribution = coordinator.attributionView else { return nil }
        NSLayoutConstraint.activate([
            pill.leadingAnchor.constraint(
                equalTo: guide.leadingAnchor,
                constant: Self.controlInset
            ),
        ])
        return CreditLineClearance(
            above: pill.bottomAnchor.constraint(
                equalTo: attribution.topAnchor,
                constant: -Self.creditLineSpacing
            ),
            flush: pill.bottomAnchor.constraint(equalTo: attribution.bottomAnchor),
            // Placed before the pills, so each of them can name it.
            onCapsule: coordinator.activityCapsule.host.map { capsule in
                pill.bottomAnchor.constraint(
                    equalTo: capsule.topAnchor,
                    constant: -Self.creditLineSpacing
                )
            }
        )
    }
}

extension MapView.Coordinator {
    /// Leaves room above the credit line for what stands on it, or closes that
    /// room when there is no line.
    ///
    /// Writes nothing when nothing changed, because activating a constraint
    /// invalidates the map's layout, and every tile-source pass asks. An absent
    /// pair is ordinary during `makeMapView`, where each pill calls this as soon
    /// as it has its own.
    func applyCreditLineClearance() {
        guard let attributionView else { return }
        let wantsFlush = attributionView.isHidden
        // The capsule takes the foot of the column while it is up.
        activityCapsule.clearance?.apply(flush: wantsFlush)
        let onCapsule = activityCapsule.isUp
        photoControlsClearance?.apply(flush: wantsFlush, onCapsule: onCapsule)
        trailDraftClearance?.apply(flush: wantsFlush, onCapsule: onCapsule)
        traceMap.clearance?.apply(flush: wantsFlush, onCapsule: onCapsule)
        applyJunctionButtonPlacement()
    }
}
#endif
