//
//  HikeCommonsPhotosTests+Withdrawal.swift
//  OpenHikesTests
//
//  A question to Commons withdrawn: by the line on screen changing under it,
//  and by the hike's screens leaving the sheet's stack. What it finds after
//  that is kept nowhere.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

extension HikeCommonsPhotosTests {
    /// The line the screen shows, which a test changes as an edit would.
    @MainActor
    private final class Screen {
        var revision = 0

        func line(of hike: Hike, revision: Int) -> HikeCommonsPhotos.Line {
            HikeCommonsOpening.line(of: hike, revision: revision) { [self] in self.revision == revision }
        }
    }

    @Test("a new line withdraws the question about the old one, and is asked about itself")
    func newLineIsAskedAbout() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2), hold: .beforeAnswering)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)
        let screen = Screen()

        let first = try #require(photos.searchIfOwed(hike, along: screen.line(of: hike, revision: 0)))
        await settleDelegateHop(until: "the first question was asked") { commons.calls == 1 }
        screen.revision = 1
        let second = try #require(photos.searchIfOwed(hike, along: screen.line(of: hike, revision: 1)))
        await second.value
        await first.value

        #expect(commons.calls == 2)
        #expect(hike.photos.count == 2)
        #expect(
            hike.photos.allSatisfy { $0.license?.sourceURL.lastPathComponent.hasPrefix("File:2-") == true },
            "only what was found along the line on screen is kept"
        )
        #expect(!photos.isSearching)
    }

    /// The hike is owed nothing once a photograph is on it, and the question
    /// about the old line can still be out for the rest.
    @Test("a new line withdraws the question about the old one with nothing asked in its place")
    func newLineOfAHikeOwedNothing() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2), hold: .afterFirst)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)

        let question = try #require(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)))
        await settleDelegateHop(until: "the first photograph was copied") { hike.photos.count == 1 }
        #expect(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike, revision: 1)) == nil)

        #expect(!photos.isSearching)
        #expect(question.isCancelled)
        // Released whatever happened, so a question that went on asking fails
        // here rather than holding the suite.
        commons.release()
        await question.value
        #expect(hike.photos.count == 1)
        #expect(commons.calls == 1)
    }

    @Test("an answer about a line the screen no longer shows is not written down")
    func answerAboutAnOldLineIsDropped() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(0), hold: .beforeAnswering)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)
        let screen = Screen()

        let question = try #require(photos.searchIfOwed(hike, along: screen.line(of: hike, revision: 0)))
        await settleDelegateHop(until: "the question was asked") { commons.calls == 1 }
        // Heard before the screen has asked about the new line: an edit
        // saved, its line not yet landed.
        screen.revision = 1
        commons.release()
        await question.value

        #expect(!hike.commonsPhotosAsked, "none along the old line says nothing about the new one")
    }

    @Test("leaving the hike's screens ends the question, keeps what landed, and asks nothing more")
    func leavingEndsTheQuestion() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2), hold: .afterFirst)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)

        let question = try #require(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)))
        await settleDelegateHop(until: "the first photograph was copied") { hike.photos.count == 1 }
        photos.end()
        #expect(!photos.isSearching)
        await question.value

        #expect(hike.photos.count == 1)
        hike.photos = []
        hike.commonsPhotosAsked = false
        #expect(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike, revision: 1)) == nil)
        #expect(commons.calls == 1)
    }

    @Test("letting go of the opening cancels its question too")
    func releasedOpeningCancels() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2), hold: .afterFirst)
        let opening = HikeCommonsOpening()
        var photos: HikeCommonsPhotos? = opening.photos(asking: commons)

        let question = try #require(photos?.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)))
        await settleDelegateHop(until: "the first photograph was copied") { hike.photos.count == 1 }
        photos = nil
        await question.value

        #expect(hike.photos.count == 1)
    }
}
