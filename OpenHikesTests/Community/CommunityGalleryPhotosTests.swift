//
//  CommunityGalleryPhotosTests.swift
//  OpenHikesTests
//
//  What a downloaded hike hands its gallery, which is not what it hands the
//  map. A photograph with no coordinate has no pin and stays in the gallery, or
//  the tile after it would open the wrong picture.
//
//  Only their index pairs the pins with the files, so where the two arrays
//  disagree the pictures stay and their places go.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Community gallery photos")
struct CommunityGalleryPhotosTests {
    private static let hikeDate = Date(timeIntervalSince1970: 1_700_000_000)

    /// Each at its own place and its own minute, so that a pairing that slipped
    /// by one shows.
    private static func pin(_ index: Int, anchored: Bool = true) -> CommunityPhotoPin {
        CommunityPhotoPin(
            capturedAt: takenAt(index),
            coordinate: anchored
                ? CLLocationCoordinate2D(latitude: latitude(index), longitude: longitude(index))
                : nil
        )
    }

    private static func takenAt(_ index: Int) -> Date {
        hikeDate.addingTimeInterval(Double(index) * 60)
    }

    /// Compared through this and not with a written-out decimal: 47.6 + 2/100
    /// is not 47.62 in binary floating point.
    private static func latitude(_ index: Int) -> Double {
        47.6 + Double(index) / 100
    }

    private static func longitude(_ index: Int) -> Double {
        12.8 + Double(index) / 100
    }

    private static func url(_ index: Int) -> URL {
        URL(fileURLWithPath: "/tmp/community-preview/photo-\(index).jpeg")
    }

    private static func detail(
        pins: [CommunityPhotoPin],
        urls: [URL]
    ) -> CommunityHikeDetail {
        CommunityHikeDetail(
            listing: .stub(),
            route: [
                RouteCoordinate(latitude: 47.63, longitude: 12.86),
                RouteCoordinate(latitude: 47.64, longitude: 12.87),
            ],
            trackDescription: "A ridge walk",
            photoPins: pins,
            photoFileURLs: urls,
            photosOnRecord: urls.count
        )
    }

    // MARK: - Every picture, in order

    @Test("every downloaded photograph is in the gallery, with its own pin")
    func galleryCarriesEveryPhotographAndItsPin() {
        let detail = Self.detail(
            pins: (0..<3).map { Self.pin($0) },
            urls: (0..<3).map(Self.url)
        )

        let photos = detail.galleryPhotos

        #expect(photos.map(\.index) == [0, 1, 2])
        #expect(photos.map(\.fileURL) == (0..<3).map(Self.url))
        #expect(photos.map(\.pin?.capturedAt) == (0..<3).map(Self.takenAt))
        #expect(photos.map(\.coordinate?.latitude) == (0..<3).map(Self.latitude))
        #expect(photos.map(\.coordinate?.longitude) == (0..<3).map(Self.longitude))
    }

    @Test("a photograph with nowhere to stand is still a photograph")
    func unanchoredPhotographsKeepTheirPlaceInTheGallery() {
        let detail = Self.detail(
            pins: [Self.pin(0), Self.pin(1, anchored: false), Self.pin(2)],
            urls: (0..<3).map(Self.url)
        )

        let photos = detail.galleryPhotos

        #expect(photos.map(\.index) == [0, 1, 2])
        #expect(photos.map(\.fileURL) == (0..<3).map(Self.url))
        #expect(photos[1].coordinate == nil)
        // The map's list leaves it out.
        #expect(detail.previewPhotos.map(\.index) == [0, 2])
        // The time is still known.
        #expect(photos[1].pin?.capturedAt == Self.takenAt(1))
    }

    @Test("the gallery photograph's identity is its place in the submission")
    func galleryPhotoIdentityIsItsIndex() {
        let photos = Self.detail(
            pins: (0..<2).map { Self.pin($0) },
            urls: (0..<2).map(Self.url)
        ).galleryPhotos

        #expect(photos.map(\.id) == photos.map(\.index))
    }

    // MARK: - When the two arrays disagree

    @Test("an inconsistent detail loses the places and keeps the pictures")
    func inconsistentDetailKeepsPicturesAndDropsPins() {
        let detail = Self.detail(
            pins: [Self.pin(0)],
            urls: (0..<3).map(Self.url)
        )

        let photos = detail.galleryPhotos

        #expect(!detail.isConsistent)
        #expect(photos.map(\.index) == [0, 1, 2])
        #expect(photos.map(\.fileURL) == (0..<3).map(Self.url))
        #expect(photos.allSatisfy { $0.pin == nil })
        #expect(photos.allSatisfy { $0.coordinate == nil })
        // The map draws nothing at all from a detail like this.
        #expect(detail.previewPhotos.isEmpty)
    }

    @Test("a hike with no photographs has an empty gallery")
    func noPhotographsIsAnEmptyGallery() {
        #expect(Self.detail(pins: [], urls: []).galleryPhotos.isEmpty)
    }
}
