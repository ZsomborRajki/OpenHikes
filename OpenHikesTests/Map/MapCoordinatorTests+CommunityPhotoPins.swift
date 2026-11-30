//
//  MapCoordinatorTests+CommunityPhotoPins.swift
//  OpenHikesTests
//
//  The previewed hike's photo pins as photographs join them one at a time,
//  which is how a curated route's Wikimedia Commons photographs land: in
//  walking order, as each thumbnail arrives.
//
//  A pin that joins is added beside the ones standing. Any other change to
//  the set takes them all down and puts them back, and doing that for every
//  photograph still to come would close a callout the hiker had just opened,
//  a dozen times over. See `MapCommunityPhotoAnnotations.swift`.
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

    private static func previewPhotos(_ count: Int) -> [CommunityPreviewPhoto] {
        (0..<count).map { index in
            CommunityPreviewPhoto(
                index: index,
                latitude: JoiningAnchor.latitude + Double(index) * JoiningAnchor.spacing,
                longitude: JoiningAnchor.longitude,
                capturedAt: Date(timeIntervalSince1970: JoiningAnchor.takenAt),
                fileURL: URL(filePath: "/commons-\(index).jpeg")
            )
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

    @Test("any other change to the photographs puts every pin up afresh")
    func otherChangeRebuildsThePins() {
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
        #expect(!coordinator.communityPhotoAnnotations.contains { pin in standing.contains { $0 === pin } })
        #expect(map.annotations.filter { $0 is CommunityPhotoMapAnnotation }.count == remaining.count)
    }
}
