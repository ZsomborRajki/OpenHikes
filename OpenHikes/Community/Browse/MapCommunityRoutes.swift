//
//  MapCommunityRoutes.swift
//  OpenHikes
//
//  Where the shared hikes in the list go: each one's line on the map, faded,
//  and the open preview's at full strength, because its screen draws no route
//  of its own.
//
//  They are other people's trails on the hiker's map, so the faded ones go under
//  the hiker's own lines (``MapOverlayPlace``).
//
//  Each has the border every line on this map has until its owner picks one,
//  black or white by the map (`MapCoordinator+LineOutlines.swift`), and faded
//  with the line.
//
//  MapKit never hit-tests an overlay, so a tap on one is worked out by
//  ``RouteHitTest``. The pins stay beside the lines, because a line is not an
//  accessibility element.
//

import Algorithms
import MapKit
import OpenHikesData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One shared hike's line, and what a tap on it opens.
struct CommunityRouteDrawing {
    let line: CommunityRouteLine
    let polyline: MKPolyline

    init(line: CommunityRouteLine) {
        self.line = line
        let coordinates = line.coordinates.map(\.clCoordinate)
        polyline = MKPolyline(coordinates: coordinates, count: coordinates.count)
    }
}

// MARK: - Shared hikes as lines on the map

extension MapView.Coordinator {
    /// Fainter than the hiker's own hikes, ``libraryLineAlpha``, which are
    /// drawn the same way. Internal so a suite can hold the two apart.
    static let communityRouteAlpha: CGFloat = 0.4
    private static let communityRouteWidth: CGFloat = 3.5
    /// The open preview's own line, at full strength and a little wider.
    private static let previewedRouteWidth: CGFloat = 5
    /// Observes the lines the browser is showing and applies them imperatively,
    /// so an answer landing redraws MapKit and no SwiftUI view.
    func observeCommunityRoutes(_ browser: CommunityBrowser, on mapView: MKMapView) {
        trackCommunityRoutes(browser, on: mapView)
        // The dot the open preview's chart stands is a point on one of the
        // lines. See `MapCommunityPreviewHighlight.swift`.
        trackCommunityPreviewHighlight(browser.preview, on: mapView)
    }

    private func trackCommunityRoutes(_ browser: CommunityBrowser, on mapView: MKMapView) {
        applyCommunityRoutes(drawnCommunityRoutes(of: browser), on: mapView)
        reobserving(self, mapView, browser) {
            _ = browser.routeLines
        } onChange: { coordinator, map, model in
            coordinator.trackCommunityRoutes(model, on: map)
        }
    }

    /// The browser's lines, or none while a trail is being drawn — see
    /// ``withdrawCommunityForDrawing(_:on:)``.
    func drawnCommunityRoutes(of browser: CommunityBrowser) -> [CommunityRouteLine] {
        isDrawingTrail ? [] : browser.routeLines
    }

    /// Rebuilds the lines wholesale: at most a page of them, when a request
    /// lands, a block hides somebody or a preview opens. The guard keeps a
    /// republish of the same lines from re-adding every overlay.
    func applyCommunityRoutes(_ lines: [CommunityRouteLine], on mapView: MKMapView) {
        guard communityRoutes.map(\.line) != lines else { return }
        if !communityRoutes.isEmpty {
            mapView.removeOverlays(communityRoutes.map(\.polyline))
            communityRoutes = []
        }
        if !lines.isEmpty {
            let drawings = lines.map(CommunityRouteDrawing.init)
            communityRoutes = drawings
            // `partitioned(by:)` answers (does not satisfy, satisfies), and each
            // half keeps the order it was given in.
            let (faded, previewed) = drawings.partitioned(by: \.line.isPreviewed)
            overlayStack.insert(faded.map(\.polyline), at: .sharedHikes, on: mapView)
            overlayStack.insert(previewed.map(\.polyline), at: .preview, on: mapView)
        }
        // Also on the way to nothing drawn, which forgets the preview that was
        // fitted. Otherwise opening the same hike again would not frame it.
        bringPreviewedRouteIntoView(on: mapView)
    }

    /// The renderer for one of the shared hikes' lines, or `nil` for any other
    /// polyline.
    func communityRouteRenderer(for polyline: MKPolyline, on mapView: MKMapView) -> MKPolylineRenderer? {
        guard let drawing = communityRoutes.first(where: { $0.polyline === polyline })
        else { return nil }
        let renderer = BorderedPolylineRenderer(polyline: polyline)
        let previewed = drawing.line.isPreviewed
        // This listing's own color, as its marker's and its row's. See
        // ``CommunityListing/tint``.
        #if os(macOS)
        let tint = NSColor(drawing.line.listing.tint)
        #else
        let tint = UIColor(drawing.line.listing.tint)
        #endif
        renderer.strokeColor = previewed ? tint : tint.withAlphaComponent(Self.communityRouteAlpha)
        // Its border fades with the line, or it would be the one part at full
        // strength.
        outlineByTheMap(renderer, on: mapView, alpha: previewed ? 1 : Self.communityRouteAlpha)
        renderer.lineWidth = previewed ? Self.previewedRouteWidth : Self.communityRouteWidth
        renderer.lineJoin = .round
        renderer.lineCap = .round
        return renderer
    }

    /// Moves the map to the open preview's route, every time a preview opens: a
    /// route already on screen may be behind the sheet.
    ///
    /// Once per preview, so that a later rebuild does not take the hiker back
    /// to a route they have panned away from. Closing the preview forgets it,
    /// so opening it again frames it again.
    private func bringPreviewedRouteIntoView(on mapView: MKMapView) {
        guard let previewed = communityRoutes.first(where: \.line.isPreviewed) else {
            fittedPreviewListingID = nil
            return
        }
        guard fittedPreviewListingID != previewed.line.id else { return }
        fittedPreviewListingID = previewed.line.id
        fit(previewed.polyline.boundingMapRect, on: mapView, animated: true)
    }
}

// MARK: - Tapping one

#if canImport(UIKit)
extension MapView.Coordinator {
    /// The shared hike a tap at `point` landed on, if any, among the lines
    /// `isAsked` picks. ``routeTapTarget(at:in:)`` owns the recognizer and the
    /// order the kinds of line are asked in. This half is apart so that a suite
    /// can ask it: a gesture's state and location are set by the touch system.
    func communityListing(
        forTapAt point: CGPoint,
        in mapView: MKMapView,
        among isAsked: (CommunityRouteDrawing) -> Bool = { _ in true }
    ) -> CommunityListing? {
        let asked = communityRoutes.filter(isAsked)
        return nearestLine(to: point, among: asked.map(\.polyline), in: mapView).map { asked[$0].line.listing }
    }
}
#endif
