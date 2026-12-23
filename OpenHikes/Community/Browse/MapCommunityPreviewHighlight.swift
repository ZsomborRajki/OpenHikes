//
//  MapCommunityPreviewHighlight.swift
//  OpenHikes
//
//  Where on a stranger's trail its elevation chart is pointing: a dot on the
//  line the map draws for the open preview.
//
//  Its own dot and not ``RouteHighlight``'s, which belongs to the hiker's
//  selected route and can still be standing on it under a pushed preview.
//  ``CommunityBrowser`` holds it beside the previewed line, and the two go
//  together.
//
//  Moved and never replaced while a finger drags it: an annotation added and
//  removed per sample would churn MapKit's views.
//

import MapKit
import SwiftUI

/// The dot on the open preview's line. Its own class, because the map tells the
/// two dots apart by class.
final class CommunityPreviewHighlightAnnotation: NSObject, MKAnnotation {
    static let reuseIdentifier = "communityPreviewHighlight"

    /// The preview this dot is for. Another hike's replaces it, because moving
    /// it would carry this one's color along.
    let listingID: String
    /// The listing's own color — its line's and its chart's.
    let tint: Color
    /// `dynamic`, because MapKit observes it to move the dot.
    @objc dynamic var coordinate: CLLocationCoordinate2D
    /// Both keys, because MapKit reads them by key-value coding once a second
    /// annotation is up. See `MapAnnotationKeyCodingTests`.
    @objc let title: String? = nil
    @objc let subtitle: String? = nil

    init(listing: CommunityListing, coordinate: CLLocationCoordinate2D) {
        listingID = listing.id
        tint = listing.tint
        self.coordinate = coordinate
        super.init()
    }
}

extension MapView.Coordinator {
    /// Observes where the open preview's chart is pointing and applies it, with
    /// no SwiftUI view evaluated. Started from
    /// ``observeCommunityRoutes(_:on:)``.
    func trackCommunityPreviewHighlight(_ browser: CommunityBrowser, on mapView: MKMapView) {
        applyCommunityPreviewHighlight(browser.previewHighlight, on: mapView)
        reobserving(self, mapView, browser) {
            _ = browser.previewHighlight
        } onChange: { coordinator, map, model in
            coordinator.trackCommunityPreviewHighlight(model, on: map)
        }
    }

    /// Adds, moves or removes the dot, in constant time: a drag calls this.
    func applyCommunityPreviewHighlight(
        _ highlight: (listing: CommunityListing, coordinate: CLLocationCoordinate2D)?,
        on mapView: MKMapView
    ) {
        guard let highlight else {
            if let dot = communityPreviewHighlight {
                mapView.removeAnnotation(dot)
                communityPreviewHighlight = nil
            }
            return
        }
        if let dot = communityPreviewHighlight, dot.listingID == highlight.listing.id {
            if dot.coordinate.latitude != highlight.coordinate.latitude
                || dot.coordinate.longitude != highlight.coordinate.longitude {
                dot.coordinate = highlight.coordinate
            }
        } else {
            if let stale = communityPreviewHighlight {
                mapView.removeAnnotation(stale)
            }
            let dot = CommunityPreviewHighlightAnnotation(
                listing: highlight.listing,
                coordinate: highlight.coordinate
            )
            communityPreviewHighlight = dot
            mapView.addAnnotation(dot)
        }
        updateHighlightOpacity(on: mapView)
    }

    /// The dot's view, or `nil` for any other annotation. Asked by `viewFor`
    /// before its last line, which draws whatever is left as the hike's own
    /// dot.
    func communityPreviewHighlightView(
        for annotation: any MKAnnotation,
        on mapView: MKMapView
    ) -> MKAnnotationView? {
        guard let dot = annotation as? CommunityPreviewHighlightAnnotation else { return nil }
        let view = highlightDotView(
            for: dot,
            tint: dot.tint,
            reuseIdentifier: CommunityPreviewHighlightAnnotation.reuseIdentifier,
            on: mapView
        )
        // In front of every pin: it starts at the trailhead, where the hike's
        // own marker stands. A balloon is drawn above its point, so the dot
        // covers only its tip.
        view.zPriority = .max
        // For UI automation, which has nothing else to tell this dot from the
        // hike's by.
        view.accessibilityIdentifier = "community-preview-highlight"
        return view
    }
}
