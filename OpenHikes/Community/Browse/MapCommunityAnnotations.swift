//
//  MapCommunityAnnotations.swift
//  OpenHikes
//
//  Where the shared hikes in the list start: a marker for each row, opening the
//  same preview the row does.
//
//  These may declutter, unlike the photo pins. The hiker can still scroll the
//  list for a hike whose marker is hidden behind another.
//

import MapKit
import OpenHikesData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One published hike, in the shape MapKit wants it.
final class CommunityMapAnnotation: NSObject, MKAnnotation {
    static let reuseIdentifier = "communityHikePin"

    /// The hike as the last answer had it, which is what a tap opens.
    private(set) var listing: CommunityListing
    @objc dynamic let coordinate: CLLocationCoordinate2D
    @objc let title: String?
    /// The row's line without the photo count, which a callout has no room for.
    @objc let subtitle: String?
    /// ``subtitle`` for VoiceOver, with the length's unit in words.
    let spokenSubtitle: String?

    init(listing: CommunityListing) {
        self.listing = listing
        coordinate = listing.coordinate
        title = listing.title
        subtitle = Self.calloutSubtitle(for: listing)
        spokenSubtitle = Self.spokenSubtitle(for: listing)
        super.init()
    }

    /// Takes on `listing` where only its date is new, as it is for a curated
    /// route each time one is fetched. Answers whether it did.
    func update(to listing: CommunityListing) -> Bool {
        var dated = listing
        dated.publishedAt = self.listing.publishedAt
        guard dated == self.listing else { return false }
        self.listing = listing
        return true
    }

    /// "8.0 km · by Anna", or "8.0 km · Loop" for a route nobody published. A
    /// half with nothing to say is left out.
    ///
    /// `nil` rather than `""` when neither has anything, because MapKit draws
    /// an empty subtitle as a blank second line. The attribution ODbL requires
    /// is on the screen this opens: see
    /// ``CommunityHikeView/curatedAttribution``.
    private static func calloutSubtitle(for listing: CommunityListing) -> String? {
        // A curated route whose line was refused has no length. See
        // ``CommunityListing/drawnDistanceMeters``.
        let distance = listing.drawnDistanceMeters.map { meters in
            HikeFormat.length(meters)
        }
        if let shape = listing.curatedFacts?.shape {
            guard let distance else { return shape.displayName }
            return String(localized: "\(distance) · \(shape.displayName)")
        }
        guard !listing.authorName.isEmpty else { return distance }
        guard let distance else { return String(localized: "by \(listing.authorName)") }
        return String(localized: "\(distance) · by \(listing.authorName)")
    }

    /// The same halves, `nil` where ``calloutSubtitle(for:)`` is.
    private static func spokenSubtitle(for listing: CommunityListing) -> String? {
        var parts: [String] = []
        if let meters = listing.drawnDistanceMeters {
            parts.append(HikeFormat.spokenLength(meters))
        }
        if let shape = listing.curatedFacts?.shape {
            parts.append(shape.displayName)
        } else if !listing.authorName.isEmpty {
            parts.append(String(localized: "by \(listing.authorName)"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

// MARK: - Community pins on the map

extension MapView.Coordinator {
    /// Observes the listings the browser is showing and applies them
    /// imperatively, so an answer landing redraws MapKit's annotations and no
    /// SwiftUI view.
    func observeCommunityPins(_ browser: CommunityBrowser, on mapView: MKMapView) {
        applyCommunityAnswer(browser, on: mapView)
        // Read whether or not they are drawn, so an answer that lands while the
        // maker is up is there when it closes.
        reobserving(self, mapView, browser) {
            _ = browser.nearbyListings
            _ = browser.commonsPins
        } onChange: { coordinator, map, model in
            coordinator.observeCommunityPins(model, on: map)
        }
    }

    /// The tab's answer as pins — or none of it while a trail is being drawn,
    /// see ``withdrawCommunityForDrawing(_:on:)``.
    private func applyCommunityAnswer(_ browser: CommunityBrowser, on mapView: MKMapView) {
        applyCommunityPins(isDrawingTrail ? [] : browser.nearbyListings, on: mapView)
        // The area's photographs come and go with the rows.
        applyCommunityCommonsPhotos(isDrawingTrail ? [] : browser.commonsPins, on: mapView)
    }

    /// Takes what the *Community* tab found off the map while a trail is being
    /// drawn, its pins, its photographs and its lines, and puts it back when
    /// the maker closes. The hiker's own hikes go and come back with them.
    ///
    /// The tab stays selected under a pushed screen, and the maker's map is the
    /// trail being drawn. Guarded on a change, because the maker calls this on
    /// every frame of a drag. What comes back is whatever the browser holds by
    /// then.
    func withdrawCommunityForDrawing(_ drawing: Bool, on mapView: MKMapView) {
        guard isDrawingTrail != drawing else { return }
        // The flag every half reads.
        withdrawAreaSearchForDrawing(drawing)
        applyLibraryLines(on: mapView)
        guard let community else { return }
        applyCommunityAnswer(community, on: mapView)
        applyCommunityRoutes(drawnCommunityRoutes(of: community), on: mapView)
    }

    func applyCommunityPins(_ listings: [CommunityListing], on mapView: MKMapView) {
        showPins(listings, in: \.communityAnnotations, on: mapView) { pin, listing in
            pin.update(to: listing)
        } make: { listing in
            CommunityMapAnnotation(listing: listing)
        }
    }

    /// A marker in this listing's own color, so that it can be matched to its
    /// row and its line: see ``CommunityListing/tint``. The hike's name is in
    /// the callout.
    func communityAnnotationView(
        for annotation: CommunityMapAnnotation,
        on mapView: MKMapView
    ) -> MKAnnotationView {
        let view = mapView.reusableView(
            MKMarkerAnnotationView.self,
            for: annotation,
            reuseIdentifier: CommunityMapAnnotation.reuseIdentifier
        )
        view.canShowCallout = true
        #if os(iOS)
        view.glyphImage = UIImage(systemName: "figure.hiking")
        view.markerTintColor = UIColor(annotation.listing.tint)
        view.rightCalloutAccessoryView = Self.calloutDisclosure()
        view.detailCalloutAccessoryView = Self.calloutLine(for: annotation)
        #endif
        // May be hidden by a neighbor. See this file's header.
        view.displayPriority = .defaultHigh
        // MapKit would speak the title alone, which does not say what kind of
        // thing it is.
        view.accessibilityLabel = Self.markerLabel(for: annotation.listing)
        view.accessibilityIdentifier = "community-hike-pin"
        return view
    }

    private static func markerLabel(for listing: CommunityListing) -> String {
        String(localized: "Community hike, \(listing.title)")
    }

    #if os(iOS)
    /// The way in from a callout. An accessory button, the only part of a
    /// callout MapKit reports a tap on. `calloutAccessoryControlTapped` in
    /// `MapCoordinator.swift` is where it lands.
    private static func calloutDisclosure() -> UIButton {
        let button = UIButton(type: .detailDisclosure)
        button.accessibilityLabel = String(localized: "Open this community hike")
        button.accessibilityIdentifier = "community-pin-open"
        return button
    }

    /// The callout's second line, looking as MapKit's own subtitle does. MapKit
    /// speaks that one as it is drawn, with a short unit.
    private static func calloutLine(for annotation: CommunityMapAnnotation) -> UILabel? {
        guard let subtitle = annotation.subtitle else { return nil }
        let label = UILabel()
        label.text = subtitle
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.accessibilityLabel = annotation.spokenSubtitle
        return label
    }
    #endif
}
