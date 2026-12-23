//
//  MapCoordinatorTests+PhotoPins.swift
//  OpenHikesTests
//
//  A hike's photographs on the map. The markers are MapKit's own and open
//  MapKit's own callout, and the assertions name the classes: a custom
//  annotation view would lose the drop animation, the selection growth and the
//  decluttering.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

extension MapCoordinatorTests {
    private enum PhotoAnchor {
        static let bendLatitude: Double = 47.6301
        static let bendLongitude: Double = 12.8802
        static let summitLatitude: Double = 47.6412
        static let summitLongitude: Double = 12.8955
        static let startTimestamp: TimeInterval = 1_700_000_000
    }

    private static let bend = CLLocationCoordinate2D(
        latitude: PhotoAnchor.bendLatitude,
        longitude: PhotoAnchor.bendLongitude
    )
    private static let summit = CLLocationCoordinate2D(
        latitude: PhotoAnchor.summitLatitude,
        longitude: PhotoAnchor.summitLongitude
    )

    @Test("a hike with no photos puts nothing on the map")
    func noPhotosDrawNoPins() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        #expect(coordinator.photoAnnotations.isEmpty)
        #expect(!map.annotations.contains { $0 is PhotoMapAnnotation })
    }

    @Test("pins published by a screen become annotations on the map")
    func publishedPinsBecomeAnnotations() async {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let first = Self.photo(at: Self.bend, offset: 0)
        let second = Self.photo(at: Self.summit, offset: 60)
        photoPins.attach([first, second]) { _ in /* unused */ }
        await settle(until: "the photo pins to reach the map") {
            coordinator.photoAnnotations.count == 2
        }

        #expect(coordinator.photoAnnotations.map(\.pin.id) == [first.id, second.id])
        let placed = map.annotations.compactMap { $0 as? PhotoMapAnnotation }
        #expect(placed.count == 2)
    }

    @Test("a screen that goes away takes its pins off the map")
    func detachingRemovesTheAnnotations() async {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let token = photoPins.attach([Self.photo(at: Self.bend, offset: 0)]) { _ in /* unused */ }
        await settle(until: "the photo pin to reach the map") {
            !coordinator.photoAnnotations.isEmpty
        }

        photoPins.detach(token: token)
        await settle(until: "the photo pin to leave the map") {
            coordinator.photoAnnotations.isEmpty
        }
        #expect(!map.annotations.contains { $0 is PhotoMapAnnotation })
    }

    /// Rebuilding drops every marker again in view of the hiker, and closes a
    /// callout they had open.
    @Test("republishing the same pins leaves the annotations alone")
    func anUnchangedRepublishKeepsTheAnnotations() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let photo = Self.photo(at: Self.bend, offset: 0)
        photoPins.attach([photo]) { _ in /* unused */ }
        await settle(until: "the photo pin to reach the map") {
            !coordinator.photoAnnotations.isEmpty
        }
        let original = try #require(coordinator.photoAnnotations.first)

        coordinator.applyPhotoPins(PhotoMapPin.pins(for: [photo]), on: map)

        #expect(coordinator.photoAnnotations.first === original)
    }

    @Test("a selection from the gallery opens that pin's callout")
    func aSelectionOpensThatPinsCallout() async {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let atBend = Self.photo(at: Self.bend, offset: 0)
        let atSummit = Self.photo(at: Self.summit, offset: 60)
        photoPins.attach([atBend, atSummit]) { _ in /* unused */ }
        await settle(until: "the photo pins to reach the map") {
            coordinator.photoAnnotations.count == 2
        }

        photoPins.select(atSummit.id)

        await settle(until: "the summit pin's callout to open") {
            map.selectedAnnotations.contains { annotation in
                (annotation as? PhotoMapAnnotation)?.pin.id == atSummit.id
            }
        }
    }

    /// ``PhotoMapPinController/select(_:)`` can come while the pins are off
    /// the map.
    @Test("a selection made before the pins arrive is answered when they do")
    func aSelectionWaitsForItsPin() async {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let photo = Self.photo(at: Self.bend, offset: 0)
        photoPins.select(photo.id)
        photoPins.attach([photo]) { _ in /* unused */ }

        await settle(until: "the pin to arrive and open") {
            map.selectedAnnotations.contains { annotation in
                (annotation as? PhotoMapAnnotation)?.pin.id == photo.id
            }
        }
    }

    /// The gallery pages through every photograph taken at a bend, and the pin
    /// previews only the first.
    @Test("a selection for a later photo at a shared point opens that point's pin")
    func aSelectionForASharedPointsLaterPhotoOpensItsPin() async {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let first = Self.photo(at: Self.bend, offset: 0)
        let second = Self.photo(at: Self.bend, offset: 60)
        photoPins.attach([first, second]) { _ in /* unused */ }
        await settle(until: "the shared pin to reach the map") {
            coordinator.photoAnnotations.count == 1
        }

        photoPins.select(second.id)

        await settle(until: "the bend's callout to open") {
            map.selectedAnnotations.contains { annotation in
                (annotation as? PhotoMapAnnotation)?.pin.id == first.id
            }
        }
    }

    /// The gallery flies the photograph back into the callout it came out of.
    @Test("a tap on a pin's photograph opens the gallery and leaves the callout up")
    func aTapLeavesTheCalloutOpen() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let photo = Self.photo(at: Self.bend, offset: 0)
        let sources = PhotoGallerySources()
        photoPins.gallerySources = sources
        var opened: [UUID] = []
        photoPins.attach([photo]) { opened.append($0) }
        await settle(until: "the photo pin to reach the map") {
            !coordinator.photoAnnotations.isEmpty
        }
        let annotation = try #require(coordinator.photoAnnotations.first)
        map.selectAnnotation(annotation, animated: false)
        let view = try #require(coordinator.mapView(map, viewFor: annotation))
        let preview = try #require(view.detailCalloutAccessoryView as? PhotoCalloutPreview)

        preview.handleTap()

        #expect(opened == [photo.id])
        #expect(preview.galleryAnchor.sources === sources, "where the gallery looks for it")
        #expect(map.selectedAnnotations.contains { $0 === annotation })
        #endif
    }

    /// The pins are republished for reasons of their own, and a request
    /// applied again would reopen a callout the hiker has closed.
    @Test("an answered selection is not applied a second time")
    func anAnsweredSelectionIsNotReapplied() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let photo = Self.photo(at: Self.bend, offset: 0)
        photoPins.attach([photo]) { _ in /* unused */ }
        await settle(until: "the photo pin to reach the map") {
            !coordinator.photoAnnotations.isEmpty
        }
        photoPins.select(photo.id)
        await settle(until: "the pin's callout to open") {
            !map.selectedAnnotations.isEmpty
        }

        let annotation = try #require(coordinator.photoAnnotations.first)
        map.deselectAnnotation(annotation, animated: false)
        coordinator.applyPhotoPinSelection(photoPins.selection, on: map)

        #expect(map.selectedAnnotations.isEmpty)
    }

    @Test("a photo pin is a marker with the photo in its callout")
    func aPhotoPinUsesMapKitsMarkerAndCallout() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        photoPins.attach([Self.photo(at: Self.bend, offset: 0)]) { _ in /* unused */ }
        await settle(until: "the photo pin to reach the map") {
            !coordinator.photoAnnotations.isEmpty
        }
        let annotation = try #require(coordinator.photoAnnotations.first)

        let view = try #require(
            coordinator.mapView(map, viewFor: annotation) as? MKMarkerAnnotationView
        )
        #expect(view.canShowCallout)
        #expect(view.glyphImage != nil)
        // MapKit must not hide a photo to declutter.
        #expect(view.displayPriority == .required)
        #expect(view.detailCalloutAccessoryView is PhotoCalloutPreview)
        // Titleless on purpose: the callout's content is the picture.
        #expect(annotation.title == nil)
        #expect(view.accessibilityIdentifier == "photo-pin")
        #expect(view.accessibilityLabel?.isEmpty == false)
        #endif
    }

    /// Both views come from one delegate callback.
    @Test("the selection dot and a photo pin get different views")
    func theHighlightDotIsNotAPhotoPin() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        photoPins.attach([Self.photo(at: Self.bend, offset: 0)]) { _ in /* unused */ }
        await settle(until: "the photo pin to reach the map") {
            !coordinator.photoAnnotations.isEmpty
        }
        let pinAnnotation = try #require(coordinator.photoAnnotations.first)

        let dot = MKPointAnnotation()
        dot.coordinate = Self.summit
        let dotView = try #require(coordinator.mapView(map, viewFor: dot))

        #expect(coordinator.mapView(map, viewFor: pinAnnotation) is MKMarkerAnnotationView)
        #expect(!(dotView is MKMarkerAnnotationView))
        #expect(!dotView.canShowCallout)
    }

    /// The markers take the hike's tint too, and a drag of the color reaches
    /// the map only through `observeRouteStyle`.
    @Test("the markers follow the route's tint")
    func markersAreRecoloredWithTheRoute() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        photoPins.attach([Self.photo(at: Self.bend, offset: 0)]) { _ in /* unused */ }
        await settle(until: "the photo pin to reach the map") {
            !coordinator.photoAnnotations.isEmpty
        }
        let annotation = try #require(coordinator.photoAnnotations.first)
        let view = try #require(
            coordinator.mapView(map, viewFor: annotation) as? MKMarkerAnnotationView
        )

        coordinator.routeTint = .purple
        coordinator.refreshPhotoPinColor(on: map)

        // `refreshPhotoPinColor` reaches the views MapKit holds. With the map
        // in no window, the one built above is not among them, so a fresh view
        // is asked for.
        let rebuilt = try #require(
            coordinator.mapView(map, viewFor: annotation) as? MKMarkerAnnotationView
        )
        #expect(rebuilt.markerTintColor == UIColor(.purple))
        #expect(view.markerTintColor != nil)
        #endif
    }

    /// MapKit calls `show(_:store:onTap:)` again for a pin that is reselected,
    /// and that path does not decode again. The glyph for a missing photo
    /// stays, so the words VoiceOver reads have to stay too.
    @Test("reselecting a pin keeps what the callout found out about the photo")
    func aReselectedPinKeepsItsUnavailableLabel() async throws {
        #if os(iOS)
        // Its own directory, never `HikePhotoStore.shared`: the host app
        // writes into that one while this suite runs.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("photo-callout-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HikePhotoStore(storageRoot: root)
        // A row with no file behind it, as for a photo added on another
        // device.
        let pin = try #require(
            PhotoMapPin.pins(for: [Self.photo(at: Self.bend, offset: 0)]).first
        )
        let preview = PhotoCalloutPreview()
        preview.show(pin, store: store) { _ in /* unused */ }
        await settle(until: "the callout to find the photo is not on this device") {
            preview.accessibilityLabel?.hasSuffix("not on this device") == true
        }

        preview.show(pin, store: store) { _ in /* unused */ }

        #expect(preview.accessibilityLabel?.hasSuffix("not on this device") == true)
        #endif
    }

    /// The one answer a reselect does not keep: the download may succeed now,
    /// and the callout is where the hiker asks again.
    @Test("reselecting a pin whose Commons copy did not download asks for it again")
    func aReselectedPinAsksAgainForADownload() async throws {
        #if os(iOS)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("photo-callout-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let commons = CommonsRefetchStub()
        commons.refuseQuestions(true)
        let store = HikePhotoStore(storageRoot: root, commons: CommonsPhotoRefetch(transport: commons.transport))
        var photo = CommonsRefetchStub.copy(of: "Lac_glacier.jpg")
        photo.latitude = Self.bend.latitude
        photo.longitude = Self.bend.longitude
        let pin = try #require(PhotoMapPin.pins(for: [photo]).first)
        let preview = PhotoCalloutPreview()
        preview.show(pin, store: store) { _ in /* unused */ }
        await settle(until: "the callout to find the copy did not download") {
            preview.accessibilityLabel?.hasSuffix("not downloaded") == true
        }

        commons.refuseQuestions(false)
        preview.show(pin, store: store) { _ in /* unused */ }
        await settle(until: "the reselect to download the copy") {
            FileManager.default.fileExists(atPath: store.url(for: photo).path)
        }

        #expect(preview.accessibilityLabel?.hasSuffix("not downloaded") == false)
        #expect(commons.questions.count == 2)
        #endif
    }

    /// A place's photographs are pinned at the place, so the two pins land on
    /// one spot. The place's kind and name say more, and its screen has the
    /// photographs.
    @Test("a place stands in front of a photograph pinned at the same spot")
    func aPlaceStandsInFrontOfItsPhotograph() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        photoPins.attach([Self.photo(at: Self.bend, offset: 0)]) { _ in /* unused */ }
        let place = TrailPlaceRow(
            place: TrailPlace(coordinate: Self.bend, name: "Bend", symbol: .viewpoint),
            anchor: TrailPlaceAnchor(distanceAlongRouteMeters: 800, offRouteMeters: 0)
        )
        placePins.attach([place]) { _ in /* unused */ }
        await settle(until: "both pins to reach the map") {
            !coordinator.photoAnnotations.isEmpty && !coordinator.hikePlaceAnnotations.isEmpty
        }

        let photoAnnotation = try #require(coordinator.photoAnnotations.first)
        let placeAnnotation = try #require(coordinator.hikePlaceAnnotations.first)
        let photoView = try #require(coordinator.mapView(map, viewFor: photoAnnotation))
        let placeView = try #require(coordinator.mapView(map, viewFor: placeAnnotation))
        #expect(placeView.zPriority.rawValue > photoView.zPriority.rawValue)
        // Still behind a selected photograph, whose callout has to come out on
        // top.
        #expect(placeView.zPriority.rawValue < MKAnnotationViewZPriority.defaultSelected.rawValue)
        #endif
    }

    private static func photo(
        at coordinate: CLLocationCoordinate2D,
        offset: TimeInterval
    ) -> HikePhoto {
        HikePhoto(
            capturedAt: Date(timeIntervalSince1970: PhotoAnchor.startTimestamp).addingTimeInterval(offset),
            coordinate: coordinate
        )
    }
}
