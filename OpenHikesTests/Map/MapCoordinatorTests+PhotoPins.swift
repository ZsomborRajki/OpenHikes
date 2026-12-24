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
        static let saddleLatitude: Double = 47.6350
        static let saddleLongitude: Double = 12.8870
        static let step: Double = 0.0001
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
    private static let saddle = CLLocationCoordinate2D(
        latitude: PhotoAnchor.saddleLatitude,
        longitude: PhotoAnchor.saddleLongitude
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

    /// The gallery and the camera both change the list under an open callout.
    @Test("a photograph open in its callout stays open while others are added, deleted and reordered")
    func anOpenPhotoStaysOpenWhileOthersChange() async throws {
        #if os(iOS)
        let hosted = try HostedPhotoMap(at: Self.bend)
        defer { hosted.dismiss() }
        let first = Self.photo(at: Self.bend, offset: 0)
        let second = Self.photo(at: Self.summit, offset: 60)
        let third = Self.photo(at: Self.saddle, offset: 120)
        let token = hosted.pins.attach([first, second]) { _ in /* unused */ }
        let open = try await hosted.openFirstPhoto()

        for photos in [[first, second, third], [first, third], [third, first]] {
            hosted.pins.update(photos, token: token)
            await hosted.window.settle(until: "the pins to be the published ones") {
                hosted.coordinator.photoAnnotations.map(\.pin.id) == photos.map(\.id)
            }
            #expect(hosted.map.selectedAnnotations.contains { $0 === open.annotation })
            #expect(hosted.coordinator.hasOpenCallout)
            #expect(open.preview.window != nil, "the photograph is still on the screen")
            #expect(hosted.map.annotations.count { $0 is PhotoMapAnnotation } == photos.count)
        }

        hosted.pins.update([third], token: token)
        await hosted.window.settle(until: "the deleted photo's callout to close") { open.preview.window == nil }
        #expect(!hosted.map.annotations.contains { $0 === open.annotation })
        #expect(!hosted.coordinator.hasOpenCallout)
        #endif
    }

    @Test("another photograph at the open one's point changes what its pin says, and leaves it open")
    func aSharedPointKeepsItsPin() async throws {
        #if os(iOS)
        let hosted = try HostedPhotoMap(at: Self.bend)
        defer { hosted.dismiss() }
        let first = Self.photo(at: Self.bend, offset: 0)
        let token = hosted.pins.attach([first]) { _ in /* unused */ }
        let open = try await hosted.openFirstPhoto()

        hosted.pins.update([first, Self.photo(at: Self.bend, offset: 60)], token: token)
        await hosted.window.settle(until: "the pin to speak for both") {
            hosted.coordinator.photoAnnotations.first?.pin.count == 2
        }
        #expect(hosted.coordinator.photoAnnotations.first === open.annotation)
        #expect(open.preview.window != nil, "the photograph is still on the screen")
        #expect(open.annotation.subtitle == "First of 2 photos taken here")
        #expect(open.view.accessibilityLabel?.hasPrefix("2 photos taken here") == true)
        #expect(open.preview.accessibilityLabel?.contains("first of 2 taken here") == true)

        hosted.pins.update([first], token: token)
        await hosted.window.settle(until: "the pin to speak for one again") {
            hosted.coordinator.photoAnnotations.first?.pin.count == 1
        }
        #expect(hosted.coordinator.photoAnnotations.first === open.annotation)
        #expect(open.annotation.subtitle == nil)
        #expect(open.view.accessibilityLabel?.hasPrefix("Photo taken") == true)
        #endif
    }

    @Test("a photograph added to a hike with fifty puts one marker on the map and takes none off")
    func anAddedPhotographMovesNoOtherMarker() {
        let coordinator = MapView.Coordinator()
        let map = MarkerCountingMap()
        let photos = (0...50).map { index in
            Self.photo(
                at: CLLocationCoordinate2D(
                    latitude: PhotoAnchor.bendLatitude + Double(index) * PhotoAnchor.step,
                    longitude: PhotoAnchor.bendLongitude
                ),
                offset: TimeInterval(index)
            )
        }
        coordinator.applyPhotoPins(PhotoMapPin.pins(for: Array(photos.dropLast())), on: map)
        #expect(map.added == 50)

        coordinator.applyPhotoPins(PhotoMapPin.pins(for: photos), on: map)

        #expect(map.added == 51)
        #expect(map.removed == 0)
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

    @Test("a load that lands after the pin's count changed speaks the new count")
    func aLateLoadSpeaksTheNewCount() async {
        #if os(iOS)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("photo-callout-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HikePhotoStore(storageRoot: root)
        let photos = [Self.photo(at: Self.bend, offset: 0), Self.photo(at: Self.bend, offset: 60)]
        let preview = PhotoCalloutPreview()

        for pin in PhotoMapPin.pins(for: Array(photos.prefix(1))) + PhotoMapPin.pins(for: photos) {
            preview.show(pin, store: store) { _ in /* unused */ }
        }
        await settle(until: "the callout to find the photo is not on this device") {
            preview.accessibilityLabel?.hasSuffix("not on this device") == true
        }

        #expect(preview.accessibilityLabel?.contains("first of 2 taken here") == true)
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

/// Counts the annotations put on and taken off, each of which the hiker sees
/// drop or vanish.
private final class MarkerCountingMap: MKMapView {
    private(set) var added = 0
    private(set) var removed = 0

    override func addAnnotations(_ annotations: [any MKAnnotation]) {
        added += annotations.count
        super.addAnnotations(annotations)
    }

    override func removeAnnotations(_ annotations: [any MKAnnotation]) {
        removed += annotations.count
        super.removeAnnotations(annotations)
    }
}

#if os(iOS)
/// Photo pins on a map in a window, the only place MapKit makes their views
/// and opens their callouts. Its photographs and its tiles are its own, and no
/// request leaves it.
@MainActor
private final class HostedPhotoMap {
    struct OpenPhoto {
        let annotation: PhotoMapAnnotation
        let view: MKAnnotationView
        let preview: PhotoCalloutPreview
    }

    /// How much ground the map shows, up and across.
    private static let meters: CLLocationDistance = 5000

    let coordinator = MapView.Coordinator()
    let map = MKMapView()
    let pins = PhotoMapPinController(store: HikePhotoStore(storageRoot: Scratch.path()))
    let window: HostedWindow
    private let sandbox = TileSandbox(reachable: false)

    init(at center: CLLocationCoordinate2D) throws {
        let controller = UIViewController()
        controller.view = map
        let tiles = TileOverlay(
            providerID: MapCoordinatorTests.osm.providerID,
            urlTemplate: MapCoordinatorTests.osm.urlTemplate,
            cache: sandbox.cache,
            autoSaveStore: sandbox.store
        )
        tiles.canReplaceMapContent = true
        map.addOverlay(tiles, level: .aboveLabels)
        map.delegate = coordinator
        window = try HostedWindow(controller: controller)
        map.setRegion(
            MKCoordinateRegion(center: center, latitudinalMeters: Self.meters, longitudinalMeters: Self.meters),
            animated: false
        )
        coordinator.observePhotoPins(pins, on: map)
    }

    /// Opens the callout of the first pin and waits for its photograph to be
    /// on the screen.
    func openFirstPhoto() async throws -> OpenPhoto {
        await window.settle(until: "the photo pin to be drawn") { [self] in
            coordinator.photoAnnotations.first.flatMap { map.view(for: $0) } != nil
        }
        let annotation = try #require(coordinator.photoAnnotations.first)
        map.selectAnnotation(annotation, animated: false)
        let view = try #require(map.view(for: annotation))
        let preview = try #require(view.detailCalloutAccessoryView as? PhotoCalloutPreview)
        await window.settle(until: "the callout to open") { [self] in
            preview.window != nil && coordinator.hasOpenCallout
        }
        return OpenPhoto(annotation: annotation, view: view, preview: preview)
    }

    func dismiss() {
        map.delegate = nil
        window.dismiss()
    }
}
#endif
