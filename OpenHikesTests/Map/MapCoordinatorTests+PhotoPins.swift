//
//  MapCoordinatorTests+PhotoPins.swift
//  OpenHikesTests
//
//  What the map does with a hike's photographs.
//
//  The interesting half is not that a marker appears — it is that the markers
//  are MapKit's own and are wired to MapKit's own callout, because that is the
//  part a rewrite would quietly replace with a custom annotation view and lose
//  the drop animation, the selection growth and the decluttering with. So the
//  assertions name the classes: an `MKMarkerAnnotationView`, a callout it is
//  allowed to show, and a ``PhotoCalloutPreview`` in the accessory slot Apple
//  provides for exactly this.
//
//  The other half is the render isolation the whole coordinator exists for. A
//  photo taken while a hike is open must redraw MapKit's annotations and
//  nothing else, and a republish that changes nothing must not even do that.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

extension MapCoordinatorTests {
    /// Two points on the Thumsee ridge, far enough apart to be separate pins.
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

    /// Rebuilding drops and re-drops every marker, which is a visible animation
    /// on a map the user is looking at — and would close a callout they had
    /// open. A republish of the same list has to be free.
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

    /// *Show on map* frames a coordinate; what has to be standing there when
    /// the hiker arrives is their photograph, not a marker among markers that
    /// they have to work out and tap. The callout is the difference.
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

    /// The order the gallery asks in — see
    /// ``PhotoMapPinController/select(_:)``. A request that arrived while the
    /// pins were off the map has to be answered when they come back, or
    /// *Show on map* opens nothing every single time.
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

    /// The gallery pages through every photograph taken from a bend, and the
    /// second of them is shown on the map at that bend's pin — whose id is not
    /// the one the pin previews.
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

    /// The gallery flies the photograph back into the callout it came out of,
    /// so that has to be standing there when it does.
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

    /// A callout the hiker has closed must stay closed. The pins are
    /// republished for reasons of their own — a photo taken, a screen coming
    /// back — and an answered request that reapplied would reopen it under them.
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

    /// The pin is built out of MapKit's pieces on purpose — see the file
    /// header. A custom `MKAnnotationView` here would look the same in a
    /// screenshot and behave differently in every other respect.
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
        // A photo is a place the user asked to be shown; MapKit must not hide
        // it to declutter.
        #expect(view.displayPriority == .required)
        #expect(view.detailCalloutAccessoryView is PhotoCalloutPreview)
        // Titleless on purpose: the picture in the accessory is the callout's
        // content, and a header reading "Photo" over a photograph says nothing.
        #expect(annotation.title == nil)
        #expect(view.accessibilityIdentifier == "photo-pin")
        #expect(view.accessibilityLabel?.isEmpty == false)
        #endif
    }

    /// The selection dot and the photo markers share one delegate callback, so
    /// the branch between them is the thing worth pinning: getting it wrong
    /// draws a photo pin as an 18pt dot, or the scrub position as a marker.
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

    /// A colour drag reaches the line through `observeRouteStyle`; the markers
    /// have to come with it, or a re-tinted route is left with pins in the
    /// previous hue until something else rebuilds them.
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

        // `refreshPhotoPinColor` reaches the views MapKit is holding, which in
        // a test that never puts the map in a window is not the one built
        // above — so the assertion is on what a fresh view is given.
        let rebuilt = try #require(
            coordinator.mapView(map, viewFor: annotation) as? MKMarkerAnnotationView
        )
        #expect(rebuilt.markerTintColor == UIColor(.purple))
        #expect(view.markerTintColor != nil)
        #endif
    }

    /// `withObservationTracking` has no way to cancel a registration, so a
    /// second one is permanent: two observers rebuilding the same annotations
    /// for the life of the map.
    @Test("observing the pins twice registers nothing the second time")
    func pinObservationIsIdempotent() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        #expect(coordinator.isObservingPhotoPins)

        let second = PhotoMapPinController()
        coordinator.observePhotoPins(second, on: map)

        #expect(coordinator.photoPinController === photoPins)
        #expect(coordinator.photoPinController !== second)
    }

    /// The callout keeps what a decode found out about the photo, because
    /// MapKit re-enters `show(_:store:onTap:)` for a pin that is reselected
    /// and that path deliberately does not decode again. The glyph survives it
    /// — the image view is untouched — so the sentence describing the glyph
    /// has to survive it too, or VoiceOver is told a photo is there while
    /// everyone else is being shown that it is not.
    @Test("reselecting a pin keeps what the callout found out about the photo")
    func aReselectedPinKeepsItsUnavailableLabel() async throws {
        #if os(iOS)
        // Its own directory, never `HikePhotoStore.shared`: the host app
        // writes into that one while this suite runs.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("photo-callout-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HikePhotoStore(storageRoot: root)
        // A row with nothing behind it: the ordinary state of a photo added on
        // another device.
        let pin = try #require(
            PhotoMapPin.pins(for: [Self.photo(at: Self.bend, offset: 0)]).first
        )
        // Built the way the map builds one — the box sizes itself from
        // ``PhotoCalloutMetrics``, so there is no frame to pass.
        let preview = PhotoCalloutPreview()
        preview.show(pin, store: store) { _ in /* unused */ }
        await settle(until: "the callout to find the photo is not on this device") {
            preview.accessibilityLabel?.hasSuffix("not on this device") == true
        }

        // The reselect.
        preview.show(pin, store: store) { _ in /* unused */ }

        #expect(preview.accessibilityLabel?.hasSuffix("not on this device") == true)
        #endif
    }

    /// The one answer a reselect does not keep: a Commons copy that could not
    /// be downloaded may come down now, and the callout is where the hiker
    /// asks again.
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

    /// A place's photographs are pinned at the place, so its camera balloon
    /// lands exactly on the place's own. The place is the one drawn in front:
    /// its kind and its name are the more useful pin, and its screen holds
    /// the photographs anyway.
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
        // And still behind a photograph somebody has selected, whose callout
        // has to come out on top.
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
