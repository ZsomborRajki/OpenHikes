//
//  MapCoordinatorTests+CommunityPhotoPins.swift
//  OpenHikesTests
//
//  The previewed hike's photo pins as photographs land around them, which is
//  how a curated route's arrive: its Wikimedia Commons photographs one at a
//  time in walking order, and its contributions whenever CloudKit answers,
//  ahead of the Commons ones in the gallery.
//
//  A pin stands for a photograph's file, not its place in the gallery, which
//  moves. One whose file is still wanted stays up, so a callout the hiker
//  opened on it stays open while the rest arrive, and *Show on Map* opens the
//  pin of the photograph it names wherever that now stands. See
//  `MapCommunityPhotoAnnotations.swift`.
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing

extension MapCoordinatorTests {
    /// Where the photographs stand: a few hundred metres apart up the Thumsee
    /// ridge, so each is a pin of its own.
    private enum JoiningAnchor {
        static let latitude = 47.63
        static let longitude = 12.88
        static let spacing = 0.002
        static let takenAt: TimeInterval = 1_700_000_000
    }

    private static func previewPhotos(_ count: Int, named name: String = "commons") -> [CommunityPreviewPhoto] {
        (0..<count).map { index in
            CommunityPreviewPhoto(
                index: index,
                latitude: JoiningAnchor.latitude + Double(index) * JoiningAnchor.spacing,
                longitude: JoiningAnchor.longitude,
                capturedAt: Date(timeIntervalSince1970: JoiningAnchor.takenAt),
                fileURL: URL(filePath: "/\(name)-\(index).jpeg")
            )
        }
    }

    /// `photos` after `ahead` landed in front of them, every place moved
    /// along — a contributed set arriving after the first Commons photographs.
    private static func moved(_ photos: [CommunityPreviewPhoto], behind ahead: Int) -> [CommunityPreviewPhoto] {
        let contributed = previewPhotos(ahead, named: "contributed").map { photo in
            var east = photo
            east.longitude += JoiningAnchor.spacing
            return east
        }
        return contributed + photos.map { photo in
            var later = photo
            later.index += ahead
            return later
        }
    }

    @Test("a photograph joining at the end adds its pin and leaves the others standing")
    func joiningPhotographAddsItsPin() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let photos = Self.previewPhotos(3)
        coordinator.applyCommunityPhotoPins(Array(photos.prefix(2)), on: map)
        let standing = coordinator.communityPhotoAnnotations

        coordinator.applyCommunityPhotoPins(photos, on: map)

        #expect(coordinator.communityPhotoAnnotations.map(\.photo) == photos)
        #expect(
            zip(standing, coordinator.communityPhotoAnnotations).allSatisfy { $0 === $1 },
            "the two already up are the same pins, never taken down"
        )
        #expect(map.annotations.filter { $0 is CommunityPhotoMapAnnotation }.count == photos.count)
    }

    @Test("a photograph moved along by others landing ahead keeps its pin, with its new place")
    func movedPhotographKeepsItsPin() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let commons = Self.previewPhotos(2)
        coordinator.applyCommunityPhotoPins(commons, on: map)
        let standing = coordinator.communityPhotoAnnotations
        let landed = Self.moved(commons, behind: 2)

        coordinator.applyCommunityPhotoPins(landed, on: map)

        #expect(coordinator.communityPhotoAnnotations.map(\.photo) == landed)
        let kept = coordinator.communityPhotoAnnotations.suffix(commons.count)
        #expect(zip(standing, kept).allSatisfy { $0 === $1 }, "the Commons pins were never taken down")
        #expect(map.annotations.filter { $0 is CommunityPhotoMapAnnotation }.count == landed.count)
    }

    @Test("a photograph taken off takes its own pin down and leaves the others standing")
    func removalTakesOnlyItsPin() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let photos = Self.previewPhotos(3)
        coordinator.applyCommunityPhotoPins(photos, on: map)
        let standing = coordinator.communityPhotoAnnotations
        // A reviewer taking the middle one off.
        let remaining = [photos[0], photos[2]]

        coordinator.applyCommunityPhotoPins(remaining, on: map)

        #expect(coordinator.communityPhotoAnnotations.map(\.photo) == remaining)
        #expect(coordinator.communityPhotoAnnotations.allSatisfy { pin in standing.contains { $0 === pin } })
        #expect(map.annotations.filter { $0 is CommunityPhotoMapAnnotation }.count == remaining.count)
    }

    /// What *Show on Map* asks from a gallery opened before a contributed set
    /// landed: the photograph it names, not the one now at its old place.
    @Test("a selection names a photograph by its file and opens its pin wherever it now stands")
    func selectionFindsThePhotographByFile() async {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let commons = Self.previewPhotos(2)
        coordinator.applyCommunityPhotoPins(Self.moved(commons, behind: 2), on: map)

        coordinator.applyCommunityPhotoPinSelection(
            CommunityPhotoPinSelection(file: commons[0].fileURL, token: 1),
            on: map
        )

        await settle(until: "the first Commons photograph's callout to open") {
            map.selectedAnnotations.contains { annotation in
                (annotation as? CommunityPhotoMapAnnotation)?.photo.fileURL == commons[0].fileURL
            }
        }
    }

    /// The hiker can change the map's style with the pins up, and nothing
    /// furnishes them again for that.
    @Test(
        "the camera on a photograph's pin stands off it, whichever accent the map is showing",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func photoPinGlyphStandsOffItsPin(style: UIUserInterfaceStyle) throws {
        let photo = try #require(Self.previewPhotos(1).first)
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let window = UIWindow(frame: map.frame)
        window.addSubview(map)
        defer { map.removeFromSuperview() }
        map.overrideUserInterfaceStyle = style == .dark ? .light : .dark
        let pin = try #require(
            MapView.Coordinator().communityPhotoAnnotationView(
                for: CommunityPhotoMapAnnotation(photo: photo),
                on: map
            ) as? MKMarkerAnnotationView
        )
        map.addSubview(pin)
        map.updateTraitsIfNeeded()
        #expect(try Self.glyphContrast(of: pin) >= 3)
        let onTheOtherMap = try Self.balloon(of: pin)

        map.overrideUserInterfaceStyle = style
        map.updateTraitsIfNeeded()

        #expect(pin.traitCollection.userInterfaceStyle == style)
        #expect(try Self.glyphContrast(of: pin) >= 3)
        let shown = try Self.balloon(of: pin)
        #expect(shown != onTheOtherMap, "the pin takes the green the map is showing")

        // As UIKit dims it while *Map Modes* is over the map.
        map.tintAdjustmentMode = .dimmed
        #expect(pin.tintAdjustmentMode == .dimmed)
        #expect(try Self.balloon(of: pin) == shown)
    }

    /// The color of a pin's balloon as the map shows it.
    private static func balloon(of pin: MKMarkerAnnotationView) throws -> UIColor {
        try #require(pin.markerTintColor).resolvedColor(with: pin.traitCollection)
    }

    /// The contrast between a pin's glyph and its balloon as the map shows them.
    /// A glyph with no color of its own is MapKit's white.
    private static func glyphContrast(of pin: MKMarkerAnnotationView) throws -> Double {
        let glyph = (pin.glyphTintColor ?? .white).resolvedColor(with: pin.traitCollection)
        return try VectorTileFixture.contrast(glyph.cgColor, balloon(of: pin).cgColor)
    }
}
