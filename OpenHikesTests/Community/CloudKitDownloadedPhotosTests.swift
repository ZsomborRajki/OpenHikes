//
//  CloudKitDownloadedPhotosTests.swift
//  OpenHikesTests
//
//  The photographs and the pins of one submission, through each of the three
//  reads that download them.
//

import CloudKit
import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Community: the photographs on a record")
struct CloudKitDownloadedPhotosTests {
    nonisolated enum Read: CaseIterable, Sendable {
        case contributedSet, hike, photoReview

        var kind: CommunityUploadKind { self == .hike ? .route : .photos }

        /// What it dates a photograph whose pin was dropped.
        @MainActor var date: Date? {
            switch self {
            case .contributedSet: published
            case .hike: CommunityListing.stub().hikeDate
            case .photoReview: CommunityPendingPhotos.stub().takenOn
            }
        }
    }

    nonisolated private static let published = Date(timeIntervalSince1970: 1_750_200_000)
    nonisolated private static let photoCount = 3
    /// The one `CommunityPendingPhotos.stub()` is of.
    nonisolated private static let name = "photo-submission-1"

    private let folder: URL
    private var downloads: URL { folder.appending(path: "downloads", directoryHint: .isDirectory) }
    private let pins = (0..<Self.photoCount).map { index in
        CommunityPhotoPin(
            capturedAt: published.addingTimeInterval(Double(index)),
            coordinate: CLLocationCoordinate2D(latitude: 47 + Double(index), longitude: 12)
        )
    }

    init() throws {
        folder = try Scratch.folder()
    }

    private func asset(_ name: String, _ contents: Data) throws -> CKAsset {
        let file = folder.appending(path: name)
        try contents.write(to: file)
        return CKAsset(fileURL: file)
    }

    /// A submission of three photographs, each file holding its own name, and
    /// what publishes it.
    ///
    /// - Parameter lost: The photographs whose files CloudKit has deleted.
    private func records(
        for read: Read,
        pins: [CommunityPhotoPin],
        lost: Set<Int> = [],
        named submissionID: String = name
    ) throws -> [CKRecord] {
        let submission = CKRecord(
            recordType: read.kind.submissionType,
            recordID: CKRecord.ID(recordName: submissionID)
        )
        if read == .hike {
            submission[CommunitySchema.Submission.route] = try asset(
                "route.json",
                JSONEncoder().encode(CommunityRouteDocument(route: Fixture.ridgeRoute))
            )
        }
        submission[read.kind.photoPinsField] = try asset(
            "\(submissionID)-pins.json",
            JSONEncoder().encode(pins)
        )
        submission[read.kind.photosField] = try (0..<Self.photoCount).map { index in
            let file = "\(submissionID)-\(index)"
            return lost.contains(index)
                ? CKAsset(fileURL: folder.appending(path: file))
                : try asset(file, Data(file.utf8))
        }
        let contribution = ReviewQueueFixture.contribution(publishing: submissionID)
        contribution[CommunitySchema.Contribution.listing] = "listing-1"
        contribution[CommunitySchema.Contribution.publishedAt] = Self.published
        return [submission, contribution]
    }

    private func open(_ read: Read, _ records: [CKRecord]) async throws -> (any CommunityReviewSubject)? {
        let transport = ScriptedCommunityDatabase(records: records).transport
        switch read {
        case .contributedSet:
            return try await transport.contributedPhotos(for: "listing-1", excluding: [], downloadingInto: downloads)
                .first
        case .hike:
            return try await transport.detail(for: .stub(submissionID: Self.name), downloadingInto: downloads)
        case .photoReview:
            return try await transport.photos(ofPending: .stub(), downloadingInto: downloads)
        }
    }

    private func contents(of files: [URL]) throws -> [String] {
        try files.map { try String(contentsOf: $0, encoding: .utf8) }
    }

    @Test("a photograph that was lost costs its own pin, and still counts as on the record", arguments: Read.allCases)
    func lostPhotograph(read: Read) async throws {
        let opened = try #require(try await open(read, records(for: read, pins: pins, lost: [1])))

        #expect(try contents(of: opened.photoFileURLs) == ["\(Self.name)-0", "\(Self.name)-2"])
        #expect(opened.photoPins == [pins[0], pins[2]])
        #expect(opened.photosOnRecord == Self.photoCount)
    }

    @Test("pins that are not one for each photograph place none of them", arguments: Read.allCases)
    func mismatchedPins(read: Read) async throws {
        let opened = try #require(try await open(read, records(for: read, pins: pins.dropLast())))

        let date = try #require(read.date)
        #expect(opened.photoFileURLs.count == Self.photoCount)
        #expect(opened.photoPins == Array(
            repeating: CommunityPhotoPin(capturedAt: date, coordinate: nil),
            count: Self.photoCount
        ))
    }

    /// A reviewer is shown how many are missing, and a hike's gallery has no
    /// room for a set with nothing in it.
    @Test("a submission that lost every photograph opens, and a contributed set is left out", arguments: Read.allCases)
    func everyPhotographLost(read: Read) async throws {
        let opened = try await open(read, records(for: read, pins: pins, lost: [0, 1, 2]))

        #expect((opened == nil) == (read == .contributedSet))
        #expect(opened?.photoFileURLs.isEmpty != false)
        #expect(opened?.photosOnRecord ?? Self.photoCount == Self.photoCount)
    }

    @Test("nothing is copied for a screen that has gone")
    func cancelled() async throws {
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let submission = try records(for: .photoReview, pins: pins)[0]

        let asked = Task { [downloads] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try CloudKitCommunityTransport.downloadedPhotos(
                of: .photos,
                in: submission,
                takenOn: Self.published,
                into: downloads
            )
        }

        await #expect(throws: CancellationError.self) { try await asked.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: downloads.path).isEmpty)
    }

    @Test("two contributed sets do not write over each other's files")
    func twoSets() async throws {
        let names = ["photos-1", "photos-2"]
        let records = try names.flatMap { try records(for: .contributedSet, pins: pins, named: $0) }

        let sets = try await ScriptedCommunityDatabase(records: records).transport
            .contributedPhotos(for: "listing-1", excluding: [], downloadingInto: downloads)

        #expect(
            try sets.map { try contents(of: $0.photoFileURLs) }
                == names.map { name in (0..<Self.photoCount).map { "\(name)-\($0)" } }
        )
    }
}
