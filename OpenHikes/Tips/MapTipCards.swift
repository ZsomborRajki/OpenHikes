//
//  MapTipCards.swift
//  OpenHikes
//
//  The main screen's tips about the map's own buttons, drawn as cards on the
//  map beside the control each one is about.
//
//  A card, never a popover: *First-run tips* in the repository instructions
//  says why. A tap on one is its own, and not the line's drawn underneath: see
//  ``MapView/Coordinator/isTapClaimed(at:in:)``.
//
//  Which card, if any, is ``MapTipPlacement``'s decision.
//

import MapKit
import SwiftUI
import TipKit
#if os(iOS)
import UIKit
#endif

struct MapTipCardState {
    /// Where the tips come from, or `nil` for a launch that shows none.
    weak var tips: AppTips?
    /// The map the card is drawn on.
    weak var mapView: MKMapView?
    /// What the card on the map is for, or `nil` while there is none.
    var shown: MapTipPlacement?

    #if os(iOS)
    /// Held weakly, because the map holds it, and as a plain view, so that a
    /// suite, which never reaches TipKit's store, can stand one in for the
    /// ``MapTipCardView``.
    weak var card: UIView?
    #endif
}

#if os(iOS)
/// A first-run tip's card on the map: TipKit's own view, inside one that says
/// the tip's words to VoiceOver itself.
///
/// MapKit collects the UIKit views on the map that are accessibility elements,
/// and TipKit draws a card in SwiftUI inside one that is not. Measured: a bare
/// `TipUIView` plainly on screen was absent from the tree, its close button
/// included.
final class MapTipCardView: UIView {
    init(_ tip: any MapTip, arrowEdge: Edge?) {
        super.init(frame: .zero)
        let content = TipUIView(tip, arrowEdge: arrowEdge)
        // The glyph in the colour its button draws it in, because the glyph is
        // what ties a card to its button.
        content.imageStyle = tip is RecordHikeTip ? Color(uiColor: .systemRed) : Color.primary
        content.translatesAutoresizingMaskIntoConstraints = false
        // Said once, by this view.
        content.accessibilityElementsHidden = true
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let words = type(of: tip)
        isAccessibilityElement = true
        accessibilityLabel = String(localized: words.titleWords)
        accessibilityValue = String(localized: words.messageWords)
        accessibilityIdentifier = "map-tip"
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "Close")) { _ in
                tip.invalidate(reason: .tipClosed)
                return true
            },
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MapTipCardView is created in code only")
    }
}
#endif

extension MapView {
    /// The map `makeUIView` builds: ``makeMapView(_:)``'s, drawing the
    /// first-run tips about its own buttons. A suite builds its map with
    /// ``makeMapView(_:)`` and gets none.
    func makeMapView(_ coordinator: Coordinator, drawingTips tips: AppTips?) -> MKMapView {
        let mapView = makeMapView(coordinator)
        coordinator.observeTips(tips, on: mapView)
        return mapView
    }
}

extension MapView.Coordinator {
    #if os(iOS)
    /// No wider than a phone held upright, so a card on a map turned sideways
    /// stays a line length rather than becoming a banner.
    private static let tipCardMaximumWidth: CGFloat = 420
    /// The gap between a card and the control it is about.
    private static let tipCardSpacing: CGFloat = 8
    #endif

    /// Starts drawing the main screen's tips on `mapView`, once.
    func observeTips(_ tips: AppTips?, on mapView: MKMapView) {
        guard let tips, tipCards.tips == nil else { return }
        tipCards.tips = tips
        tipCards.mapView = mapView
        trackTips(tips, animated: false)
    }

    private func trackTips(_ tips: AppTips, animated: Bool) {
        syncMapTips(animated: animated)
        reobserving(self, tips) {
            _ = tips.main.currentTip
            _ = tips.creationAudience
        } onChange: { coordinator, model in
            coordinator.trackTips(model, animated: true)
        }
    }

    /// Puts on the map the card the due tip calls for, and takes off one it no
    /// longer does.
    func syncMapTips(animated: Bool) {
        #if os(iOS)
        guard let tips = tipCards.tips, let mapView = tipCards.mapView else { return }
        let due = tips.main.currentTip
        let wanted = MapTipPlacement(
            tipID: due?.id,
            creationTipsAreWanted: tips.creationAudience.wantsTips,
            pillIsOffered: trailDraftController?.isAvailable == true,
            areaSearchIsIdle: isAreaSearchOffered && community?.isSearching != true
        )
        guard wanted != tipCards.shown else { return }
        removeTipCard(animated: animated)
        // Every tip a placement is decided for is one of the map's own.
        guard let wanted, let mapTip = due as? any MapTip else { return }
        addTipCard(for: mapTip, at: wanted, on: mapView, animated: animated)
        #endif
    }

    /// Retires `tip`, whose control the hiker has just tapped.
    func controlUsed(retiring tip: some Tip) {
        tipCards.tips?.used(tip)
    }

    /// ``controlUsed(retiring:)`` for the pill's two buttons, whose first tap
    /// on an empty list also says this is a new hiker. See
    /// ``CreationTipsAudience``.
    func pillUsed(retiring tip: some Tip) {
        tipCards.tips?.pillUsed(retiring: tip)
    }

    /// The pill's card takes the pill's own fade as the sheet rises past it —
    /// see ``applySheetTop(on:)``.
    func applyTipCardAlpha(_ alpha: CGFloat) {
        #if os(iOS)
        guard case .abovePill = tipCards.shown,
              let card = tipCards.card,
              card.alpha != alpha else { return }
        card.alpha = alpha
        #endif
    }

    /// The opacity a card arrives at: the sheet's own over the pill, and full
    /// under *Search this area*, which no sheet covers.
    func tipCardRestingAlpha(at placement: MapTipPlacement) -> CGFloat {
        switch placement {
        case .abovePill: sheetAlpha
        case .underAreaSearch: 1
        }
    }
}

#if os(iOS)
private extension MapView.Coordinator {
    func addTipCard(for tip: any MapTip, at placement: MapTipPlacement, on mapView: MKMapView, animated: Bool) {
        let anchor: UIView?
        let arrowEdge: Edge?
        switch placement {
        case .abovePill:
            // No arrow: TipKit draws one in the middle of an edge, which over
            // a pill on the leading edge would point at the middle of the map.
            anchor = trailDraftControls
            arrowEdge = nil
        case .underAreaSearch:
            anchor = areaSearchControl
            arrowEdge = .top
        }
        guard let anchor else { return }

        let card = MapTipCardView(tip, arrowEdge: arrowEdge)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.alpha = 0
        mapView.addSubview(card)
        switch placement {
        case .abovePill: place(card, above: anchor, on: mapView)
        case .underAreaSearch: place(card, under: anchor, on: mapView)
        }
        tipCards.card = card
        tipCards.shown = placement
        card.fadeMapControl(
            visible: true,
            restingAlpha: tipCardRestingAlpha(at: placement),
            animated: animated
        ) { false }
    }

    /// Directly over the pill, against its leading edge and as wide as the map
    /// allows. The constraint to the pill is what moves the card with it.
    func place(_ card: UIView, above pill: UIView, on mapView: MKMapView) {
        let trailing = mapView.safeAreaLayoutGuide.trailingAnchor
        let fill = card.trailingAnchor.constraint(equalTo: trailing, constant: -MapView.controlInset)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: pill.leadingAnchor),
            card.bottomAnchor.constraint(equalTo: pill.topAnchor, constant: -Self.tipCardSpacing),
            card.trailingAnchor.constraint(lessThanOrEqualTo: trailing, constant: -MapView.controlInset),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: Self.tipCardMaximumWidth),
            fill,
        ])
    }

    /// Under *Search this area* and centered on it, and below the weather
    /// badge, which sits directly under the strip the pill is in.
    ///
    /// Its width comes from the guide whose leading edge
    /// ``MapView/Coordinator/controlsLeadingConstraint`` pulls in past the
    /// side panel, which keeps the card out from behind it.
    func place(_ card: UIView, under control: UIView, on mapView: MKMapView) {
        let guide = controlsLeadingConstraint?.firstItem as? UILayoutGuide ?? mapView.safeAreaLayoutGuide
        let fill = card.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: MapView.controlInset)
        fill.priority = .defaultHigh
        let snug = card.topAnchor.constraint(equalTo: control.bottomAnchor, constant: Self.tipCardSpacing)
        snug.priority = .defaultLow
        // From the guide's top, the safe area's, which is where the badge is
        // placed in both of the screen's shapes.
        let badge = card.topAnchor.constraint(
            greaterThanOrEqualTo: guide.topAnchor,
            constant: MapAreaSearchView.badgeClearance
        )
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: control.centerXAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: MapView.controlInset),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: Self.tipCardMaximumWidth),
            card.topAnchor.constraint(greaterThanOrEqualTo: control.bottomAnchor, constant: Self.tipCardSpacing),
            fill,
            snug,
            badge,
        ])
    }

    func removeTipCard(animated: Bool) {
        let card = tipCards.card
        tipCards.card = nil
        tipCards.shown = nil
        guard let card else { return }
        // Interaction goes at once, as a fading map control's does — see
        // `MapControlFade.swift`.
        card.isUserInteractionEnabled = false
        guard animated else {
            card.removeFromSuperview()
            return
        }
        UIView.animate(withDuration: UIView.mapControlFadeDuration) {
            card.alpha = 0
        } completion: { _ in
            card.removeFromSuperview()
        }
    }
}
#endif
