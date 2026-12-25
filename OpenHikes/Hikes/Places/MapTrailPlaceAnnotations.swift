//
//  MapTrailPlaceAnnotations.swift
//  OpenHikes
//
//  A trail's places as MapKit markers, in their kind's color: the maker's, a
//  saved hike's, and the pale ones found around it.
//
//  A balloon and not the numbered dot a stop is, because a place is not on the
//  line: its tip points at the ground it is about.
//

import Algorithms
import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

final class TrailPlaceAnnotation: NSObject, MKAnnotation {
    /// Whose pin it is, which says how it is drawn and what a tap on it opens.
    enum Role {
        /// The drawing's: the maker's place sheet.
        case draft
        /// A saved hike's: the place's screen.
        case hike
        /// Found around a saved hike and not on it yet, and so drawn pale: its
        /// card. See ``TrailPlacesAround``.
        case candidate
    }

    static let reuseIdentifier = "trailPlace"

    @objc dynamic let coordinate: CLLocationCoordinate2D
    let place: TrailPlace
    /// How far along the trail it sits, or `nil` where that cannot be said.
    let anchor: TrailPlaceAnchor?
    let role: Role

    @objc var title: String? { place.displayName }

    /// What it is and where: all that identifies a place with no name. The kind
    /// is left out when it is already the title, so an unnamed spring does not
    /// read "Water · Water".
    @objc var subtitle: String? {
        let distance = anchor.map { measured in
            HikeFormat.length(measured.distanceAlongRouteMeters)
        }
        let parts = [kind, distance].compacted()
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ")
    }

    private var kind: String? { place.name.isEmpty ? nil : place.symbol?.label }

    /// The title and the subtitle for VoiceOver, with the distance in words.
    func spokenLabel(locale: Locale = .autoupdatingCurrent) -> String {
        let distance = anchor.map { measured in
            HikeFormat.spokenLength(measured.distanceAlongRouteMeters, locale: locale)
        }
        return [title, kind, distance].compacted().joined(separator: ", ")
    }

    init(row: TrailPlaceRow, role: Role) {
        place = row.place
        coordinate = row.place.clCoordinate
        anchor = row.anchor
        self.role = role
    }

    static let candidatePinAlpha: CGFloat = 0.5

    /// One step in front of an unselected photograph's. A place's photographs
    /// are pinned *at* the place, and their balloon would hide the kind's color
    /// and glyph. A selected photograph still comes to the front, at
    /// `.defaultSelected`.
    static let heldPinZPriority = MKAnnotationViewZPriority(
        rawValue: MKAnnotationViewZPriority.defaultUnselected.rawValue + 1
    )

    /// Not the whole row: how far off the line a place without an anchor is
    /// changes with every leg drawn, and the pin does not say it.
    func matches(_ row: TrailPlaceRow) -> Bool {
        place == row.place && anchor == row.anchor
    }
}

extension TrailPlaceSymbol {
    var tint: Color {
        switch self {
        case .camp: .green
        case .caution: .red
        case .junction: .gray
        case .parking: .blue
        case .shelter: .orange
        case .summit: .brown
        case .viewpoint: .teal
        case .water: .cyan
        }
    }
}

extension TrailPlace {
    var tint: Color { symbol?.tint ?? .indigo }
}

extension MapView.Coordinator {
    func trailPlaceAnnotationView(
        for annotation: TrailPlaceAnnotation,
        on mapView: MKMapView
    ) -> MKAnnotationView {
        let view = mapView.reusableView(
            MKMarkerAnnotationView.self,
            for: annotation,
            reuseIdentifier: TrailPlaceAnnotation.reuseIdentifier
        )
        let isCandidate = annotation.role == .candidate
        #if os(iOS)
        view.glyphImage = UIImage(systemName: annotation.place.systemImageName)
        // A place that could be added is pale, and gives way when the map is
        // crowded, where the hike's own never do.
        let tint = UIColor(annotation.place.tint)
        view.markerTintColor = isCandidate
            ? tint.withAlphaComponent(TrailPlaceAnnotation.candidatePinAlpha)
            : tint
        view.displayPriority = isCandidate ? .defaultHigh : .required
        view.accessibilityIdentifier = switch annotation.role {
        case .draft: "trail-draft-place"
        case .hike: "hike-place"
        case .candidate: "hike-place-candidate"
        }
        view.accessibilityLabel = annotation.spokenLabel()
        #endif
        view.zPriority = isCandidate ? .min : TrailPlaceAnnotation.heldPinZPriority
        view.canShowCallout = false
        return view
    }

    /// A tap on one of a saved hike's place pins, which opens that place's
    /// screen, or on a pale one, which opens its card. Answers whether it was
    /// one.
    func selectHikePlaceAnnotation(_ view: MKAnnotationView, on mapView: MKMapView) -> Bool {
        guard let place = view.annotation as? TrailPlaceAnnotation, place.role != .draft else { return false }
        guard place.role == .hike else { return selectPlaceCandidateAnnotation(place, on: mapView) }
        // An annotation left selected swallows the next tap on it.
        mapView.deselectAnnotation(place, animated: false)
        if hikePlaceController?.open(place.place.id) == true {
            HapticMoment.targetHit.play()
        }
        return true
    }
}
