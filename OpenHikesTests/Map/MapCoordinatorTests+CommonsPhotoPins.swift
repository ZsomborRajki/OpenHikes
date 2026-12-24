//
//  MapCoordinatorTests+CommonsPhotoPins.swift
//  OpenHikesTests
//
//  Commons photographs on a real `MKMapView`: the *Community* tab's and the
//  maker's stand side by side, the same photograph included, and an answer that
//  changed nothing but its order moves nothing on either.
//

import CoreLocation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing

extension MapCoordinatorTests {
    /// Inside the region ``makeMap(_:_:)`` frames, a hundred metres apart.
    private enum PinCamera {
        static let latitude: Double = 37.3350
        static let longitude: Double = -122.0300
        static let step: Double = 0.001
        static let takenTimestamp: TimeInterval = 1_600_000_000
        static let takenAt = Date(timeIntervalSince1970: takenTimestamp)
    }

    private static func pinnedPhoto(
        _ index: Int,
        standing: Bool = true,
        in folder: URL = FileManager.default.temporaryDirectory
    ) -> CommonsPhoto {
        CommonsPhoto(
            pin: CommunityPhotoPin(
                capturedAt: PinCamera.takenAt,
                coordinate: standing
                    ? CLLocationCoordinate2D(
                        latitude: PinCamera.latitude + Double(index) * PinCamera.step,
                        longitude: PinCamera.longitude
                    )
                    : nil
            ),
            fileURL: folder.appendingPathComponent("pins-\(index).jpeg"),
            credit: CommonsPhotoCredit(
                author: nil,
                license: HikePhotoLicense(
                    name: "CC0",
                    url: nil,
                    sourceURL: URL(string: "https://commons.wikimedia.org/wiki/File:p\(index).jpg")
                        ?? URL(filePath: "/")
                )
            )
        )
    }

    /// The pins of one class on `map`, by identity: what moving nothing means.
    private static func drawn<Pin: CommonsPhotoAnnotation>(
        _ pin: Pin.Type,
        on map: MKMapView
    ) -> Set<ObjectIdentifier> {
        Set(map.annotations.compactMap { $0 as? Pin }.map(ObjectIdentifier.init))
    }

    @Test("each surface's photographs are its own: a pass over one, reordered or changed, leaves the other's")
    func commonsPhotoPinsStayApart() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        // The second photograph on both surfaces at once.
        let community = [Self.pinnedPhoto(0), Self.pinnedPhoto(1)]
        let maker = [Self.pinnedPhoto(1), Self.pinnedPhoto(2)]

        coordinator.applyCommunityCommonsPhotos(community, on: map)
        coordinator.applyTrailDraftPhotos(maker, on: map)
        let communityPins = Self.drawn(CommunityCommonsPhotoAnnotation.self, on: map)
        let makerPins = Self.drawn(TrailDraftPhotoAnnotation.self, on: map)
        #expect(communityPins.count == 2)
        #expect(makerPins.count == 2, "the photograph on both is a pin on each")

        // The same answers in another order move nothing on either surface.
        coordinator.applyCommunityCommonsPhotos(community.reversed(), on: map)
        coordinator.applyTrailDraftPhotos(maker.reversed(), on: map)
        #expect(Self.drawn(CommunityCommonsPhotoAnnotation.self, on: map) == communityPins)
        #expect(Self.drawn(TrailDraftPhotoAnnotation.self, on: map) == makerPins)

        // A new answer on one surface replaces that surface's pins alone.
        coordinator.applyCommunityCommonsPhotos([Self.pinnedPhoto(3)], on: map)
        #expect(Self.drawn(TrailDraftPhotoAnnotation.self, on: map) == makerPins)
        let replaced = map.annotations.compactMap { $0 as? CommunityCommonsPhotoAnnotation }
        #expect(replaced.map(\.photo) == [Self.pinnedPhoto(3)])

        coordinator.applyTrailDraftPhotos([], on: map)
        #expect(!map.annotations.contains { $0 is TrailDraftPhotoAnnotation })
        #expect(Self.drawn(CommunityCommonsPhotoAnnotation.self, on: map) == Set(replaced.map(ObjectIdentifier.init)))
        #endif
    }

    /// A second search in the maker adds to the first.
    @Test("a photograph that joins the others leaves their thumbnails standing")
    func joiningCommonsPhotographLeavesTheOthers() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        // One with no place is no pin, and no reason to draw the rest again.
        let photos = [Self.pinnedPhoto(0), Self.pinnedPhoto(1, standing: false), Self.pinnedPhoto(2)]
        coordinator.applyTrailDraftPhotos(photos, on: map)
        let standing = Self.drawn(TrailDraftPhotoAnnotation.self, on: map)
        #expect(standing.count == 2)

        coordinator.applyTrailDraftPhotos(photos, on: map)
        #expect(Self.drawn(TrailDraftPhotoAnnotation.self, on: map) == standing)

        coordinator.applyTrailDraftPhotos(photos + [Self.pinnedPhoto(3)], on: map)
        let joined = Self.drawn(TrailDraftPhotoAnnotation.self, on: map)
        #expect(joined.count == 3)
        #expect(joined.isSuperset(of: standing))
        #endif
    }

    /// Each search of the *Community* tab downloads into a folder of its own,
    /// and deletes the one before the last.
    @Test("a photograph found again keeps its thumbnail and takes on the new file")
    func aPhotographFoundAgainKeepsItsPin() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        coordinator.applyCommunityCommonsPhotos([Self.pinnedPhoto(0), Self.pinnedPhoto(1)], on: map)
        let standing = Self.drawn(CommunityCommonsPhotoAnnotation.self, on: map)

        let folder = Scratch.path()
        let again = (0...2).map { Self.pinnedPhoto($0, in: folder) }
        coordinator.applyCommunityCommonsPhotos(again, on: map)

        let drawn = Self.drawn(CommunityCommonsPhotoAnnotation.self, on: map)
        #expect(drawn.count == 3)
        #expect(drawn.isSuperset(of: standing))
        #expect(coordinator.communityCommonsPhotoAnnotations.map(\.photo) == again, "a tap opens the new files")
        #endif
    }

    @Test("a photograph with no place to stand is no pin on either surface")
    func aPhotographWithNoPlaceIsNoPin() {
        let nowhere = Self.pinnedPhoto(0, standing: false)

        #expect(CommunityCommonsPhotoAnnotation(photo: nowhere) == nil)
        #expect(TrailDraftPhotoAnnotation(photo: nowhere) == nil)
    }
}
