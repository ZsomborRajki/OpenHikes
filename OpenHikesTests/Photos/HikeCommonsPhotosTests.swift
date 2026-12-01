//
//  HikeCommonsPhotosTests.swift
//  OpenHikesTests
//
//  What a hike with no photographs does with Wikimedia Commons the first time
//  it is opened: asks once, copies each photograph credited as it lands, and
//  writes down that Commons answered only when it did.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

@MainActor
@Suite("Hike Commons photos")
struct HikeCommonsPhotosTests {
    private struct Refusal: Error {}

    /// Commons, answering from memory and counting how often it was asked.
    nonisolated private final class StubCommons: CommonsPhotoSourcing, @unchecked Sendable {
        enum Answer {
            /// This many photographs along the line, each a real JPEG.
            case photos(Int)
            /// No answer: the route could not be asked about.
            case unanswered
        }

        private let answer: Answer
        /// Whether the question waits after the first photograph has landed,
        /// until ``release()`` or a cancellation.
        private let holdsAfterFirst: Bool
        private let asked = Mutex(0)
        private let gate = AsyncStream<Void>.makeStream()

        init(_ answer: Answer, holdsAfterFirst: Bool = false) {
            self.answer = answer
            self.holdsAfterFirst = holdsAfterFirst
        }

        var calls: Int { asked.withLock { $0 } }

        func release() { gate.continuation.finish() }

        @concurrent
        func photos(along route: [RouteCoordinate], downloadingInto directory: URL) async throws -> [CommonsPhoto] {
            try await photos(along: route, downloadingInto: directory) { _ in /* nobody is listening */ }
        }

        @concurrent
        func photos(
            along route: [RouteCoordinate],
            downloadingInto directory: URL,
            progress: @Sendable (CommonsRouteProgress) async -> Void
        ) async throws -> [CommonsPhoto] {
            asked.withLock { $0 += 1 }
            guard case .photos(let count) = answer else { throw CommonsRouteFailure.unanswered }
            let photos = try Self.photos(count, along: route, in: directory)
            await progress(.picked(photos.count))
            for (slot, photo) in photos.enumerated() {
                await progress(.landed(slot: slot, photo: photo))
                if slot == 0, holdsAfterFirst {
                    for await _ in gate.stream { /* ends on release or cancellation */ }
                }
            }
            return photos
        }

        @concurrent
        func photos(
            in area: CommunitySearchArea,
            avoiding shown: Set<URL>,
            downloadingInto directory: URL
        ) async -> [CommonsPhoto] {
            []
        }

        private static func photos(
            _ count: Int,
            along route: [RouteCoordinate],
            in directory: URL
        ) throws -> [CommonsPhoto] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return try (0..<count).map { index in
                let photo = CommonsPhoto(
                    pin: CommunityPhotoPin(
                        capturedAt: Date(timeIntervalSince1970: 1_600_000_000),
                        coordinate: route[index + 1].clCoordinate
                    ),
                    fileURL: directory.appendingPathComponent("commons-\(index).jpeg"),
                    credit: CommonsPhotoCredit(
                        author: "Hiker \(index)",
                        license: HikePhotoLicense(
                            name: "CC BY-SA 4.0",
                            url: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/"),
                            sourceURL: URL(string: "https://commons.wikimedia.org/wiki/File:\(index).jpg")
                                ?? URL(filePath: "/")
                        )
                    )
                )
                try PhotoDiscoveryFixture.sampleImageData().write(to: photo.fileURL)
                return photo
            }
        }
    }

    /// One opening of a hike's screen, with its downloads in a directory of
    /// the suite's own.
    ///
    /// A test holds what ``photos(asking:save:)`` makes until its question is
    /// answered, and reads it afterwards: letting it go is leaving the hike's
    /// screen, which cancels the question.
    private final class Opening {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HikeCommonsPhotosTests-\(UUID().uuidString)", isDirectory: true)
        let sandbox = PhotoStoreSandbox()

        func photos(
            asking source: StubCommons?,
            save: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }
        ) -> HikeCommonsPhotos {
            HikeCommonsPhotos(
                source: { source },
                root: root,
                store: sandbox.store,
                libraryWriter: StubPhotoLibraryWriter(),
                save: save
            )
        }

        var downloads: [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        }

        deinit { try? FileManager.default.removeItem(at: root) }
    }

    @Test("a hike with no photographs is given what Commons has along its line, credited, once")
    func copiesWhatCommonsHas() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = StubCommons(.photos(2))
        let opening = Opening()
        let photos = opening.photos(asking: commons)

        await photos.searchIfOwed(hike, along: hike.route)?.value

        #expect(hike.photos.count == 2)
        #expect(hike.photos.allSatisfy { $0.license?.name == "CC BY-SA 4.0" })
        #expect(Set(hike.photos.compactMap(\.importedAuthorName)) == ["Hiker 0", "Hiker 1"])
        #expect(hike.photos.allSatisfy { !$0.isOwn }, "somebody else's pictures are never offered for publishing")
        #expect(hike.photos.allSatisfy { $0.matchEvidence == .place })
        #expect(hike.commonsPhotosAsked)
        #expect(!photos.isSearching)
        #expect(photos.searchIfOwed(hike, along: hike.route) == nil)
        #expect(opening.photos(asking: commons).searchIfOwed(hike, along: hike.route) == nil)
        #expect(commons.calls == 1)
        await settleDelegateHop(until: "the downloads were deleted") { opening.downloads.isEmpty }
    }

    @Test("an answer of none is written down, and never asked again")
    func noneIsAnAnswer() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = StubCommons(.photos(0))
        let opening = Opening()
        let photos = opening.photos(asking: commons)

        await photos.searchIfOwed(hike, along: hike.route)?.value

        #expect(hike.photos.isEmpty)
        #expect(hike.commonsPhotosAsked)
        #expect(!photos.isSearching)
        #expect(opening.photos(asking: commons).searchIfOwed(hike, along: hike.route) == nil)
        #expect(commons.calls == 1)
    }

    @Test("no answer is not written down: the next opening asks again, and this one does not")
    func noAnswerIsAskedAgainNextTime() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = StubCommons(.unanswered)
        let opening = Opening()
        let photos = opening.photos(asking: commons)

        await photos.searchIfOwed(hike, along: hike.route)?.value

        #expect(!hike.commonsPhotosAsked)
        #expect(!photos.isSearching)
        #expect(photos.searchIfOwed(hike, along: hike.route) == nil, "a turn of the phone asks nothing again")
        let next = opening.photos(asking: commons)
        await next.searchIfOwed(hike, along: hike.route)?.value
        #expect(!next.isSearching)
        #expect(commons.calls == 2)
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
        let commons = StubCommons(.photos(2))
        let opening = Opening()

        for hike in [photographed, recording, answered, lineless] {
            #expect(opening.photos(asking: commons).searchIfOwed(hike, along: hike.route) == nil)
        }
        #expect(commons.calls == 0)
    }

    @Test("a launch that may not ask asks nothing")
    func noSourceAsksNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        let photos = Opening().photos(asking: nil)

        #expect(photos.searchIfOwed(hike, along: hike.route) == nil)
        #expect(!photos.isSearching)
    }

    @Test("each photograph is on the hike as it lands, before the answer is in")
    func copiedAsEachLands() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = StubCommons(.photos(2), holdsAfterFirst: true)
        let opening = Opening()
        let photos = opening.photos(asking: commons)

        let question = try #require(photos.searchIfOwed(hike, along: hike.route))
        await settleDelegateHop(until: "the first photograph was copied") { hike.photos.count == 1 }

        #expect(photos.isSearching)
        #expect(hike.commonsPhotosAsked, "a photograph that landed is Commons answering")
        commons.release()
        await question.value
        #expect(hike.photos.count == 2)
    }

    @Test("leaving the hike's screen stops the question, and keeps what landed")
    func leavingStopsTheQuestion() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = StubCommons(.photos(2), holdsAfterFirst: true)
        let opening = Opening()
        var photos: HikeCommonsPhotos? = opening.photos(asking: commons)

        let question = try #require(photos?.searchIfOwed(hike, along: hike.route))
        await settleDelegateHop(until: "the first photograph was copied") { hike.photos.count == 1 }
        photos = nil
        await question.value

        #expect(hike.photos.count == 1)
    }

    @Test("an answer the store refuses to keep is not an answer")
    func refusedSaveLeavesItUnasked() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = StubCommons(.photos(0))
        let opening = Opening()
        let photos = opening.photos(asking: commons) { _ in throw Refusal() }

        await photos.searchIfOwed(hike, along: hike.route)?.value

        #expect(!photos.isSearching)
        #expect(commons.calls == 1)
        #expect(!hike.commonsPhotosAsked)
    }

    @Test("a hike deleted while Commons is asked gains nothing")
    func deletedHikeGainsNothing() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        try context.save()
        let commons = StubCommons(.photos(2), holdsAfterFirst: true)
        let opening = Opening()
        let photos = opening.photos(asking: commons)

        let question = try #require(photos.searchIfOwed(hike, along: hike.route))
        await settleDelegateHop(until: "the first photograph was copied") { hike.photos.count == 1 }
        context.delete(hike)
        try context.save()
        commons.release()
        await question.value

        #expect(!hike.isAttached)
        #expect(!photos.isSearching)
    }
}
