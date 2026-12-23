//
//  CommunityImportContributionTests.swift
//  OpenHikesTests
//
//  A saved trail holds the photographs other hikers contributed to it as well
//  as the author's, because the preview it is saved from draws both.
//
//  A contributed copy is stamped with the listing, so that it is never sent
//  back as the hiker's own (``HikePhoto/isOwn``): it is already on the listing,
//  and would be there twice. It carries its contributor's name itself, because
//  ``Hike/importedAuthorName`` names whoever published the walk.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community import contributions")
struct CommunityImportContributionTests {
    private static let listingID = "listing-1"
    private static let takenOn = Date(timeIntervalSince1970: 1_700_000_000)

    /// Real JPEGs, removed when the test leaves. The import reads the format
    /// out of the file (``ImageDataFormat/detect(in:)``), so it would refuse a
    /// placeholder.
    private final class Staging {
        let directory: URL

        init() {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "CommunityImportContributionTests-\(UUID().uuidString)",
                    isDirectory: true
                )
            try? FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        func files(_ names: [String]) -> [URL] {
            names.map { name in
                let url = directory.appendingPathComponent("\(name).jpeg", isDirectory: false)
                try? PhotoDiscoveryFixture.sampleImageData().write(to: url)
                return url
            }
        }
    }

    private static func pin(_ index: Int) -> CommunityPhotoPin {
        CommunityPhotoPin(
            capturedAt: takenOn.addingTimeInterval(Double(index) * 60),
            coordinate: CLLocationCoordinate2D(
                latitude: 47.6 + Double(index) / 1000,
                longitude: 12.8
            )
        )
    }

    private static func contribution(
        id: String,
        author: String,
        files: [URL],
        pins: [CommunityPhotoPin] = []
    ) -> CommunityPhotoContribution {
        CommunityPhotoContribution(
            id: id,
            photoSubmissionID: "\(id)-submission",
            authorName: author,
            authorID: "\(id)-author",
            publishedAt: takenOn,
            photoPins: pins.isEmpty ? files.indices.map { pin($0) } : pins,
            photoFileURLs: files,
            photosOnRecord: files.count
        )
    }

    private static func detail(
        ownFiles: [URL] = [],
        ownPins: [CommunityPhotoPin] = [],
        contributions: [CommunityPhotoContribution] = []
    ) -> CommunityHikeDetail {
        CommunityHikeDetail(
            listing: .stub(),
            route: Fixture.ridgeRoute,
            trackDescription: "A ridge walk",
            photoPins: ownPins.isEmpty ? ownFiles.indices.map { pin($0) } : ownPins,
            photoFileURLs: ownFiles,
            photosOnRecord: ownFiles.count,
            contributions: contributions
        )
    }

    private func imported(
        _ detail: CommunityHikeDetail,
        in sandbox: PhotoStoreSandbox
    ) async throws -> Hike {
        let context = try Fixture.modelContext()
        let outcome = await CommunityImport.importHike(
            detail,
            into: context,
            store: sandbox.store
        )
        return try #require(outcome.hike)
    }

    @Test("a saved hike holds the photographs contributed to the trail as well as its author's")
    func contributedPhotographsAreSaved() async throws {
        let staging = Staging()
        let sandbox = PhotoStoreSandbox()
        let hike = try await imported(
            Self.detail(
                ownFiles: staging.files(["own-0"]),
                contributions: [
                    Self.contribution(
                        id: "c1",
                        author: "Bence",
                        files: staging.files(["c1-0", "c1-1"])
                    ),
                ]
            ),
            in: sandbox
        )

        #expect(
            hike.photos.count == 3,
            "the author's one and the two contributed to the trail"
        )
    }

    @Test("a contributed copy carries its contributor's credit, and the author's carries none")
    func contributedCopiesCarryTheirCredit() async throws {
        let staging = Staging()
        let sandbox = PhotoStoreSandbox()
        let hike = try await imported(
            Self.detail(
                ownFiles: staging.files(["own-0"]),
                contributions: [
                    Self.contribution(id: "c1", author: "Bence", files: staging.files(["c1-0"])),
                    Self.contribution(id: "c2", author: "Cili", files: staging.files(["c2-0"])),
                ]
            ),
            in: sandbox
        )

        let credits = Set(hike.photos.compactMap(\.importedAuthorName))
        #expect(credits == ["Bence", "Cili"])
        #expect(
            hike.photos.filter { $0.importedAuthorName == nil }.count == 1,
            "the author's own photograph is credited by the hike, not by itself"
        )
    }

    @Test("a contribution published without a name still arrives, uncredited")
    func anUncreditedContributionStillArrives() async throws {
        let staging = Staging()
        let sandbox = PhotoStoreSandbox()
        let hike = try await imported(
            Self.detail(
                contributions: [
                    Self.contribution(id: "c1", author: "", files: staging.files(["c1-0"])),
                ]
            ),
            in: sandbox
        )

        let photo = try #require(hike.photos.first)
        #expect(hike.photos.count == 1)
        #expect(photo.importedAuthorName == nil)
        #expect(!photo.isOwn, "no credit is not the same as the hiker's own")
    }

    @Test("contributed copies are nobody's to publish, so nothing offers to send them back")
    func contributedCopiesAreNotTheHikersOwn() async throws {
        let staging = Staging()
        let sandbox = PhotoStoreSandbox()
        let hike = try await imported(
            Self.detail(
                ownFiles: staging.files(["own-0"]),
                contributions: [
                    Self.contribution(
                        id: "c1",
                        author: "Bence",
                        files: staging.files(["c1-0", "c1-1"])
                    ),
                ]
            ),
            in: sandbox
        )

        #expect(hike.photos.allSatisfy { $0.importedFromListingID == Self.listingID })
        #expect(hike.photos.allSatisfy { !$0.isOwn })
        #expect(
            CommunityPublisher.ownPhotos(of: hike).isEmpty,
            "a saved hike has nothing of its own to contribute back"
        )
    }

    /// Each set is a record of its own. One whose pins and files disagree
    /// cannot say which photograph was taken where.
    @Test("a contribution whose pins do not describe its files costs only that set")
    func oneBadSetCostsOnlyItself() async throws {
        let staging = Staging()
        let sandbox = PhotoStoreSandbox()
        let hike = try await imported(
            Self.detail(
                ownFiles: staging.files(["own-0"]),
                contributions: [
                    Self.contribution(
                        id: "bad",
                        author: "Bence",
                        files: staging.files(["bad-0", "bad-1"]),
                        pins: [Self.pin(0)]
                    ),
                    Self.contribution(id: "good", author: "Cili", files: staging.files(["good-0"])),
                ]
            ),
            in: sandbox
        )

        #expect(hike.photos.count == 2, "the author's one and the set that still describes itself")
        #expect(hike.photos.compactMap(\.importedAuthorName) == ["Cili"])
    }

    @Test("a submission whose pins do not describe its files still brings the contributions")
    func aMismatchedSubmissionStillBringsTheContributions() async throws {
        let staging = Staging()
        let sandbox = PhotoStoreSandbox()
        let hike = try await imported(
            Self.detail(
                ownFiles: staging.files(["own-0", "own-1"]),
                ownPins: [Self.pin(0)],
                contributions: [
                    Self.contribution(id: "c1", author: "Bence", files: staging.files(["c1-0"])),
                ]
            ),
            in: sandbox
        )

        #expect(hike.photos.count == 1, "the author's pairing is unusable and the contribution is not")
        #expect(hike.photos.first?.importedAuthorName == "Bence")
        #expect(hike.route.count == Fixture.ridgeRoute.count, "and the walk is untouched either way")
    }

    @Test("a contributed photograph keeps the place it was taken")
    func contributedPhotographsKeepTheirPins() async throws {
        let staging = Staging()
        let sandbox = PhotoStoreSandbox()
        let pinned = CLLocationCoordinate2D(latitude: 47.6305, longitude: 12.8605)
        let hike = try await imported(
            Self.detail(
                contributions: [
                    Self.contribution(
                        id: "c1",
                        author: "Bence",
                        files: staging.files(["c1-0"]),
                        pins: [CommunityPhotoPin(capturedAt: Self.takenOn, coordinate: pinned)]
                    ),
                ]
            ),
            in: sandbox
        )

        let photo = try #require(hike.photos.first)
        #expect(photo.coordinate?.latitude == pinned.latitude)
        #expect(photo.coordinate?.longitude == pinned.longitude)
        #expect(photo.capturedAt == Self.takenOn)
    }
}
