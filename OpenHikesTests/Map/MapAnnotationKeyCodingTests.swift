//
//  MapAnnotationKeyCodingTests.swift
//  OpenHikesTests
//
//  Every annotation this app puts on a map answers to `title` and `subtitle`.
//
//  `MKAnnotation` makes both optional to Swift, but MapKit reads them with
//  `valueForKey:` while it lays a marker's label out, so a class that leaves
//  one out takes the process down with `valueForUndefinedKey:`. MapKit measures
//  labels only once a second pin is up, so a feature's own tests miss it.
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing

@Suite("Map annotation key coding")
struct MapAnnotationKeyCodingTests {
    /// A new `MKAnnotation` class belongs here: one that is missing is not
    /// checked.
    private static let annotationClasses: [(name: String, type: NSObject.Type)] = [
        ("TrailDraftDroppedPin", TrailDraftDroppedPin.self),
        ("TrailDraftWaypointAnnotation", TrailDraftWaypointAnnotation.self),
        ("TrailPlaceAnnotation", TrailPlaceAnnotation.self),
        ("TrailDraftTravelTimeAnnotation", TrailDraftTravelTimeAnnotation.self),
        ("TrailDraftRoutingAnnotation", TrailDraftRoutingAnnotation.self),
        ("CommunityMapAnnotation", CommunityMapAnnotation.self),
        ("CommunityPhotoMapAnnotation", CommunityPhotoMapAnnotation.self),
        ("CommunityPreviewHighlightAnnotation", CommunityPreviewHighlightAnnotation.self),
        ("CommonsPhotoAnnotation", CommonsPhotoAnnotation.self),
        ("CommunityCommonsPhotoAnnotation", CommunityCommonsPhotoAnnotation.self),
        ("TrailDraftPhotoAnnotation", TrailDraftPhotoAnnotation.self),
        ("PhotoMapAnnotation", PhotoMapAnnotation.self),
        ("WalkTimeLeftAnnotation", WalkTimeLeftAnnotation.self),
        ("RouteTrimHandleAnnotation", RouteTrimHandleAnnotation.self),
    ]

    @Test("every annotation answers to title")
    func everyAnnotationAnswersToTitle() {
        for annotation in Self.annotationClasses {
            #expect(
                annotation.type.instancesRespond(to: NSSelectorFromString("title")),
                "\(annotation.name) is not key value coding-compliant for title"
            )
        }
    }

    /// A pin with nothing to say under its heading says it with `nil`, not by
    /// leaving the key undeclared.
    @Test("every annotation answers to subtitle")
    func everyAnnotationAnswersToSubtitle() {
        for annotation in Self.annotationClasses {
            #expect(
                annotation.type.instancesRespond(to: NSSelectorFromString("subtitle")),
                "\(annotation.name) is not key value coding-compliant for subtitle"
            )
        }
    }
}
