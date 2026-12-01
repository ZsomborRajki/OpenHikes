//
//  HikeCommonsPhotosTests.swift
//  OpenHikesTests
//
//  What a hike with no photographs does with Wikimedia Commons the first time
//  it is opened: asks once, copies each photograph credited as it lands, and
//  writes down that Commons answered only when it did. A question withdrawn —
//  by a new line, or by the hike's screens leaving — is
//  `HikeCommonsPhotosTests+Withdrawal.swift`.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Hike Commons photos")
struct HikeCommonsPhotosTests {
    private struct Refusal: Error {}

    @Test("a hike with no photographs is given what Commons has along its line, credited, once")
    func copiesWhatCommonsHas() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2))
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)

        await photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike))?.value

        #expect(hike.photos.count == 2)
        #expect(hike.photos.allSatisfy { $0.license?.name == "CC BY-SA 4.0" })
        #expect(Set(hike.photos.compactMap(\.importedAuthorName)) == ["Hiker 0", "Hiker 1"])
        #expect(hike.photos.allSatisfy { !$0.isOwn }, "somebody else's pictures are never offered for publishing")
        #expect(hike.photos.allSatisfy { $0.matchEvidence == .place })
        #expect(hike.commonsPhotosAsked)
        #expect(!photos.isSearching)
        #expect(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike, revision: 1)) == nil)
        #expect(opening.photos(asking: commons).searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) == nil)
        #expect(commons.calls == 1)
        await settleDelegateHop(until: "the downloads were deleted") { opening.downloads.isEmpty }
    }

    @Test("an answer of none is written down, and never asked again")
    func noneIsAnAnswer() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(0))
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)

        await photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike))?.value

        #expect(hike.photos.isEmpty)
        #expect(hike.commonsPhotosAsked)
        #expect(!photos.isSearching)
        #expect(opening.photos(asking: commons).searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) == nil)
        #expect(commons.calls == 1)
    }

    @Test("no answer is not written down: the next opening asks again, and this one does not")
    func noAnswerIsAskedAgainNextTime() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.unanswered)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)

        await photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike))?.value

        #expect(!hike.commonsPhotosAsked)
        #expect(!photos.isSearching)
        #expect(
            photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) == nil,
            "a turn of the phone asks nothing again"
        )
        let next = opening.photos(asking: commons)
        await next.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike))?.value
        #expect(!next.isSearching)
        #expect(commons.calls == 2)
    }

    @Test("photographs found of which none could be kept are no answer")
    func nothingKeptIsNoAnswer() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.unreadable(2))
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)

        await photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike))?.value

        #expect(hike.photos.isEmpty)
        #expect(!hike.commonsPhotosAsked, "the next opening asks again")
        #expect(!photos.isSearching)
    }

    @Test("a hike with photographs, being recorded, already answered, or with no line, is not asked")
    func onlyAHikeOwedTheQuestion() throws {
        let context = try Fixture.modelContext()
        let photographed = Fixture.hike(in: context) { hike in
            hike.addPhoto(HikePhoto(capturedAt: .now))
        }
        let recording = Fixture.hike(in: context) { $0.isRecording = true }
        let answered = Fixture.hike(in: context) { $0.commonsPhotosAsked = true }
        let lineless = Fixture.hike(in: context, route: [])
        let commons = HikeCommonsStub(.photos(2))
        let opening = HikeCommonsOpening()

        for hike in [photographed, recording, answered, lineless] {
            #expect(opening.photos(asking: commons).searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) == nil)
        }
        #expect(commons.calls == 0)
    }

    @Test("a launch that may not ask asks nothing")
    func noSourceAsksNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        let photos = HikeCommonsOpening().photos(asking: nil)

        #expect(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) == nil)
        #expect(!photos.isSearching)
    }

    @Test("each photograph is on the hike as it lands, before the answer is in")
    func copiedAsEachLands() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2), hold: .afterFirst)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)

        let question = try #require(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)))
        await settleDelegateHop(until: "the first photograph was copied") { hike.photos.count == 1 }

        #expect(photos.isSearching)
        #expect(hike.commonsPhotosAsked, "a photograph kept is Commons answering")
        commons.release()
        await question.value
        #expect(hike.photos.count == 2)
    }

    /// The answer holds every photograph again, the first included, and
    /// copying it again would undo the hiker's delete.
    @Test("a photograph deleted while the rest are landing stays deleted")
    func deletionWhileLandingHolds() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2), hold: .afterFirst)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)

        let question = try #require(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)))
        await settleDelegateHop(until: "the first photograph was copied") { hike.photos.count == 1 }
        hike.photos = []
        try context.save()
        commons.release()
        await question.value

        #expect(hike.photos.map(\.importedAuthorName) == ["Hiker 1"])
    }

    @Test("an answer the store refuses to keep is not an answer")
    func refusedSaveLeavesItUnasked() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(0))
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons) { _ in throw Refusal() }

        await photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike))?.value

        #expect(!photos.isSearching)
        #expect(commons.calls == 1)
        #expect(!hike.commonsPhotosAsked)
    }

    @Test("a hike deleted while Commons is asked gains nothing")
    func deletedHikeGainsNothing() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        try context.save()
        let commons = HikeCommonsStub(.photos(2), hold: .afterFirst)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)

        let question = try #require(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)))
        await settleDelegateHop(until: "the first photograph was copied") { hike.photos.count == 1 }
        context.delete(hike)
        try context.save()
        commons.release()
        await question.value

        #expect(!hike.isAttached)
        #expect(!photos.isSearching)
    }
}
