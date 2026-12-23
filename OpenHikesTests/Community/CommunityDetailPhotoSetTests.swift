//
//  CommunityDetailPhotoSetTests.swift
//  OpenHikesTests
//
//  Where each of a downloaded hike's photographs was taken, and which of them a
//  reviewer keeps.
//
//  Taking a photograph off a submission rewrites the record's photographs from
//  the copies on this device, so after a partial download it would also delete
//  one nobody decided about. ``CommunityHikeDetail/hasEveryPhoto`` guards that.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Community detail photo set")
struct CommunityDetailPhotoSetTests {
    private static let hikeDate = Date(timeIntervalSince1970: 1_700_000_000)

    /// Each at its own place and its own minute, so that a pairing that slipped
    /// by one shows.
    private static func pin(_ index: Int, anchored: Bool = true) -> CommunityPhotoPin {
        CommunityPhotoPin(
            capturedAt: hikeDate.addingTimeInterval(Double(index) * 60),
            coordinate: anchored
                ? CLLocationCoordinate2D(latitude: latitude(index), longitude: longitude(index))
                : nil
        )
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
        urls: [URL],
        onRecord: Int? = nil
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
            photosOnRecord: onRecord ?? urls.count
        )
    }

    private static func whole(_ count: Int) -> CommunityHikeDetail {
        detail(
            pins: (0..<count).map { pin($0) },
            urls: (0..<count).map { url($0) }
        )
    }

    // MARK: - Where each photograph was taken

    @Test("every anchored photograph keeps its own place and time")
    func anchoredPhotographsKeepTheirOwnPins() {
        let photos = Self.whole(3).previewPhotos

        #expect(photos.map(\.index) == [0, 1, 2])
        #expect(photos.map(\.fileURL) == (0..<3).map(Self.url))
        let taken: [Date] = (0..<3).map { Self.hikeDate.addingTimeInterval(Double($0) * 60) }
        #expect(photos.map(\.capturedAt) == taken)
        #expect(photos.map(\.latitude) == (0..<3).map(Self.latitude))
    }

    /// The ones after it keep their index, which pairs them with their file.
    @Test("an unanchored photograph is left off the map without renumbering the rest")
    func unanchoredPhotographsAreLeftOff() {
        let detail = Self.detail(
            pins: [Self.pin(0), Self.pin(1, anchored: false), Self.pin(2)],
            urls: (0..<3).map(Self.url)
        )

        let photos = detail.previewPhotos

        #expect(photos.map(\.index) == [0, 2])
        #expect(photos.map(\.fileURL) == [Self.url(0), Self.url(2)])
        #expect(photos.map(\.latitude) == [0, 2].map(Self.latitude))
    }

    /// A pin might then stand where a *different* photograph was taken.
    @Test("pins and files that disagree draw no pins at all")
    func inconsistentArraysDrawNothing() {
        let detail = Self.detail(
            pins: [Self.pin(0), Self.pin(1)],
            urls: (0..<3).map(Self.url)
        )

        #expect(detail.previewPhotos.isEmpty)
        #expect(!detail.isConsistent)
    }

    // MARK: - Which ones a reviewer is keeping

    /// Sorted, because the two record fields pair by position: in set order, a
    /// photograph would be published under another's coordinate.
    @Test("kept photographs come back in index order, each with its own pin")
    func keptPhotographsKeepTheirOrder() {
        let detail = Self.whole(4)

        let kept = detail.keptPhotos(at: [3, 0, 2])

        #expect(kept.map(\.fileURL) == [Self.url(0), Self.url(2), Self.url(3)])
        #expect(kept.map(\.pin) == [Self.pin(0), Self.pin(2), Self.pin(3)])
    }

    /// A reviewer may take every photograph off, and that has to reach the
    /// transport as an empty list and not as nothing to do.
    @Test("keeping none comes back empty")
    func keepingNoneComesBackEmpty() {
        #expect(Self.whole(2).keptPhotos(at: []).isEmpty)
    }

    /// The screen cannot send one. Trusted, it would crash in the middle of a
    /// decision.
    @Test("an index past the end is ignored")
    func indexesPastTheEndAreIgnored() {
        #expect(Self.whole(2).keptPhotos(at: [0, 9]).map(\.fileURL) == [Self.url(0)])
    }

    /// This answer is uploaded, so a wrong pairing would be published.
    @Test("a detail whose arrays disagree keeps nothing")
    func inconsistentArraysKeepNothing() {
        let detail = Self.detail(pins: [Self.pin(0)], urls: (0..<2).map(Self.url))

        #expect(detail.keptPhotos(at: [0, 1]).isEmpty)
    }

    // MARK: - Whether removal may be offered at all

    @Test("a complete download may have photographs taken off it")
    func aCompleteDownloadIsEditable() {
        #expect(Self.whole(3).hasEveryPhoto)
    }

    /// One asset CloudKit could not hand back.
    @Test("a download that lost a photograph may not")
    func aPartialDownloadIsNotEditable() {
        let detail = Self.detail(
            pins: (0..<2).map { Self.pin($0) },
            urls: (0..<2).map(Self.url),
            onRecord: 3
        )

        #expect(!detail.hasEveryPhoto)
        // Only the editing is withheld: the hike can still be published.
        #expect(detail.previewPhotos.count == 2)
    }

    /// Partial, it would put the strip's explanation on a screen with no strip.
    @Test("a hike with no photographs is complete")
    func noPhotographsIsComplete() {
        #expect(Self.whole(0).hasEveryPhoto)
    }
}
