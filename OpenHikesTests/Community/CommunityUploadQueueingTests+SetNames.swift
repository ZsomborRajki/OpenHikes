//
//  CommunityUploadQueueingTests+SetNames.swift
//  OpenHikesTests
//
//  The names a removal request about photographs is written from. The hike's
//  columns have the last set's alone, and nothing lists the others.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension CommunityUploadQueueingTests {
    @Test("a photograph has the name of every set it went with, and never that of the hike's own upload")
    func photographsNameTheirSets() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let (first, both, second) = Self.threePhotos
        hike.photos = [first, both, second]

        await land(.route, "submission-1", holding: [first], on: hike)
        await land(.photos, "set-1", holding: [first, both], on: hike)
        await land(.photos, "set-2", holding: [both, second], on: hike)

        #expect(hike.photos.map(\.contributedInSubmissions) == [["set-1"], ["set-1", "set-2"], ["set-2"]])
        #expect(hike.contributedPhotoSubmissions == ["set-1", "set-2"])
        #expect(hike.communityPhotoSubmissionID == "set-2")
    }

    /// Whatever finds a set to be gone. The list of what each upload held is on
    /// the device that sent it, and the hiker can ask from another.
    @Test("a set that is gone takes its name off its photographs, on any device", arguments: [true, false])
    func aGoneSetTakesItsName(isTheSender: Bool) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let (first, both, second) = Self.threePhotos
        hike.photos = [first, both, second]
        await land(.photos, "set-1", holding: [first, both], on: hike)
        await land(.photos, "set-2", holding: [both, second], on: hike)
        if !isTheSender { hike.sentCommunityPhotos = [] }

        #expect(CommunityWaitingCheck.forget(.photos, submissionID: "set-2", of: hike))

        #expect(hike.photos.map(\.contributedInSubmissions) == [["set-1"], ["set-1"], nil])
        #expect(hike.contributedPhotoSubmissions == ["set-1"])
        #expect(hike.photos.map(\.hasBeenSentToCommunity) == [true, true, !isTheSender])
    }

    @Test("a set whose notice finds it gone leaves only the names of the others")
    func aSetGoneByItsNotice() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let (first, both, second) = Self.threePhotos
        hike.photos = [first, both, second]
        await land(.photos, "set-1", holding: [first, both], on: hike)
        await land(.photos, "set-2", holding: [both, second], on: hike, isQueued: false)
        let transport = StubCommunityTransport()
        transport.queueingScript = [.uploadGone]

        let outcome = await CommunityUploadQueueing.finish(.photos, hike: hike, transport: transport)

        #expect(outcome == .refused(.uploadGone))
        #expect(hike.photos.map(\.contributedInSubmissions) == [["set-1"], ["set-1"], nil])
    }

    /// Releases up to 1.8.1 dated the photographs and wrote the set's name in
    /// the hike's column alone, which the next set takes. A photograph sent again
    /// kept its first date, so nothing says which ones the set held, and any of
    /// them can be the last one left.
    @Test("the set a release named in the hike's column keeps its name when another is sent")
    func anEarlierReleasesSetKeepsItsName() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        var (withTheHike, inTheSet, new) = Self.threePhotos
        withTheHike.sentToCommunityAt = Date(timeIntervalSince1970: 1_700_000_000)
        inTheSet.sentToCommunityAt = Date(timeIntervalSince1970: 1_700_009_000)
        hike.photos = [withTheHike, inTheSet, new]
        hike.communityPhotoSubmissionID = "set-1"
        hike.communityPhotoContributionID = "contribution-1"

        await land(.photos, "set-2", holding: [new], on: hike)

        #expect(hike.photos.map(\.contributedInSubmissions) == [["set-1"], ["set-1"], ["set-2"]])
        #expect(hike.photos.first?.sentToCommunityAt == withTheHike.sentToCommunityAt)
        #expect(hike.contributedPhotoSubmissions == ["set-1", "set-2"])
    }

    /// The hike's columns are on disk and this device's own row is not: the two
    /// are in different stores.
    @Test("a set that only this device's row can name is kept when that row missed the save")
    func aHalfSavedReplacementKeepsTheName() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let photo = HikePhoto()
        hike.photos = [photo]
        hike.communityPhotoSubmissionID = "set-2"
        hike.unansweredPhotoUpload = UnansweredCommunityUpload(
            submissionID: "set-2",
            photoIDs: [photo.id],
            lastSentAt: .now,
            replacedSubmissionID: "set-1"
        )

        let outcome = await CommunityUploadQueueing.finish(.photos, hike: hike, transport: StubCommunityTransport())

        #expect(outcome == .submitted)
        #expect(hike.contributedPhotoSubmissions == ["set-1", "set-2"])
    }

    /// The name went with the last of them. Read back off the disk, because it
    /// is asked for long after.
    @Test("a set whose photographs were deleted is named by the device that sent it", arguments: [true, false])
    func deletedPhotographsLeaveTheirSetNamed(isFromThisBuild: Bool) async throws {
        let sandbox = try StoreSandbox()
        try await sandbox.withStore { context in
            let hike = Fixture.hike(in: context)
            let (withTheHike, deleted, kept) = Self.threePhotos
            hike.photos = [withTheHike, deleted, kept]
            await land(.route, "submission-1", holding: [withTheHike], on: hike)
            if isFromThisBuild {
                await land(.photos, "set-1", holding: [deleted], on: hike)
            } else {
                hike.communityPhotoSubmissionID = "set-1"
            }
            hike.removePhoto(id: withTheHike.id)
            hike.removePhoto(id: deleted.id)
            await land(.photos, "set-2", holding: [kept], on: hike)
        }
        try sandbox.withStore { context in
            let hike = try #require(try context.fetch(FetchDescriptor<Hike>()).first)
            #expect(hike.photos.count == 1)
            #expect(hike.contributedPhotoSubmissions == ["set-1", "set-2"], "and the hike's own upload is no set")
        }
    }

    /// The names are mirrored and the list is not, so what another device found
    /// out reaches this one through the photographs.
    @Test("a set another device struck off is not named by this one's list")
    func aSetStruckOffElsewhereIsNotNamed() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]
        await land(.photos, "set-1", holding: hike.photos, on: hike)

        hike.photos = hike.photos.map { photo in
            var photo = photo
            photo.contributedInSubmissions = nil
            return photo
        }

        #expect(!hike.sentCommunityPhotos.isEmpty)
        #expect(hike.contributedPhotoSubmissions.isEmpty)
    }

    private static var threePhotos: (HikePhoto, HikePhoto, HikePhoto) { (HikePhoto(), HikePhoto(), HikePhoto()) }
}
