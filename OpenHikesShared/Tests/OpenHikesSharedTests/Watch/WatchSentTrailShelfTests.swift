//
//  WatchSentTrailShelfTests.swift
//  OpenHikesSharedTests
//
//  What the watch does with a trail the phone sent it (#1992): which copies
//  it keeps, as the library it holds lists them, which arrival replaces the
//  copy kept, whichever of a trail sent and an answer lands first, and when
//  opening the trail draws the copy kept rather than the trail held. The
//  watch has no test bundle, so `WatchModel` only asks these.
//

import Foundation
@testable import OpenHikesShared
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Trails sent to the watch")
struct WatchSentTrailShelfTests {
    // MARK: Keeping

    @Test("a sent trail is kept while the library lists it as sent")
    func listedTrailIsKept() {
        let library = Fixture.library(sent: [Fixture.trailA], at: 30)
        #expect(WatchSentTrailShelf.keeps(Fixture.trailA, sentAt: Fixture.at(10), under: library))
    }

    @Test("a library sent after the trail that no longer lists it lets it go")
    func laterLibraryWithoutTheTrailLetsItGo() {
        let library = Fixture.library(sent: [Fixture.trailB], at: 30)
        #expect(!WatchSentTrailShelf.keeps(Fixture.trailA, sentAt: Fixture.at(10), under: library))
        // A phone a build behind says nothing of sent hikes, and lists none.
        let older = WatchLibraryDigest(hikes: [], sentAt: Fixture.at(30))
        #expect(!WatchSentTrailShelf.keeps(Fixture.trailA, sentAt: Fixture.at(10), under: older))
    }

    @Test("a library from before the send says nothing about the trail, which stays")
    func earlierLibraryKeepsTheTrail() {
        // The package and the library cross by different doors, in either
        // order: this library left the phone before the hiker pressed Send.
        let library = Fixture.library(sent: [], at: 10)
        #expect(WatchSentTrailShelf.keeps(Fixture.trailA, sentAt: Fixture.at(20), under: library))
        #expect(WatchSentTrailShelf.keeps(Fixture.trailA, sentAt: Fixture.at(20), under: .empty))
    }

    @Test("a later read of a trail replaces the copy kept, and an earlier one does not")
    func laterReadReplacesTheCopyKept() {
        let kept = Fixture.package(Fixture.trailA, at: 20)
        #expect(WatchSentTrailShelf.replaces(nil, with: kept))
        #expect(WatchSentTrailShelf.replaces(kept, with: Fixture.package(Fixture.trailA, at: 30)))
        #expect(!WatchSentTrailShelf.replaces(kept, with: Fixture.package(Fixture.trailA, at: 10)))
        #expect(!WatchSentTrailShelf.replaces(kept, with: Fixture.package(Fixture.trailA, at: 20)))
    }

    // MARK: The latest read

    @Test("an answer for a trail listed as sent is kept before the trail sent lands, which cannot then replace it")
    func answerAheadOfTheSendIsKept() {
        // Sent at 10 and still being packaged; edited, opened here, and
        // answered with a read at 30, which lands first.
        let library = Fixture.library(sent: [Fixture.trailA], at: 10)
        let answer = Fixture.package(Fixture.trailA, at: 30, title: "Edited")
        #expect(WatchSentTrailShelf.keeps(answer: answer, kept: nil, under: library))

        let sent = Fixture.package(Fixture.trailA, at: 10)
        #expect(WatchSentTrailShelf.copy(keeping: sent, kept: answer, held: answer) == nil)
        #expect(WatchSentTrailShelf.copy(keeping: sent, kept: answer, held: nil) == nil)
    }

    @Test("an answer is kept only for a trail kept or listed as sent, and only as a later read")
    func answerIsKeptOnlyForASentTrail() {
        let listingB = Fixture.library(sent: [Fixture.trailB], at: 10)
        let answer = Fixture.package(Fixture.trailA, at: 30)
        #expect(!WatchSentTrailShelf.keeps(answer: answer, kept: nil, under: listingB))
        #expect(!WatchSentTrailShelf.keeps(answer: answer, kept: nil, under: .empty))
        // A copy kept is a sent trail a library has not taken off yet.
        let earlier = Fixture.package(Fixture.trailA, at: 20)
        let later = Fixture.package(Fixture.trailA, at: 40)
        #expect(WatchSentTrailShelf.keeps(answer: answer, kept: earlier, under: .empty))
        #expect(!WatchSentTrailShelf.keeps(answer: answer, kept: later, under: .empty))
    }

    @Test("a trail sent that lands behind a later answer keeps the answer's read")
    func sentTrailBehindALaterAnswerKeepsTheAnswer() {
        let sent = Fixture.package(Fixture.trailA, at: 10)
        let answer = Fixture.package(Fixture.trailA, at: 30, title: "Edited")
        #expect(WatchSentTrailShelf.copy(keeping: sent, kept: nil, held: answer) == answer)
        // Another trail held, or an earlier read of this one, says nothing.
        let other = Fixture.package(Fixture.trailB, at: 30)
        let older = Fixture.package(Fixture.trailA, at: 5)
        #expect(WatchSentTrailShelf.copy(keeping: sent, kept: nil, held: other) == sent)
        #expect(WatchSentTrailShelf.copy(keeping: sent, kept: nil, held: older) == sent)
        // Sent again since, it is the latest read.
        let again = Fixture.package(Fixture.trailA, at: 40)
        #expect(WatchSentTrailShelf.copy(keeping: again, kept: answer, held: answer) == again)
    }

    // MARK: Asking for a copy missing

    @Test("the watch asks for each trail listed as sent that it keeps no copy of, in the library's order")
    func asksForTheTrailsItLacks() {
        let library = Fixture.library(sent: [Fixture.trailC, Fixture.trailA, Fixture.trailB], at: 30)
        let asked = WatchSentTrailShelf.trailsToAsk(under: library, replacing: .empty, keeping: [Fixture.trailA])
        #expect(asked == [Fixture.trailC, Fixture.trailB])
        #expect(WatchSentTrailShelf.trailsToAsk(under: library, replacing: nil, keeping: [Fixture.trailA]) == asked)
        let keepingAll = [Fixture.trailA, Fixture.trailB, Fixture.trailC]
        #expect(WatchSentTrailShelf.trailsToAsk(under: library, replacing: nil, keeping: keepingAll).isEmpty)
    }

    @Test("a library turning the junction warnings on asks for every trail listed as sent, kept or not")
    func warningsComingOnAskForEveryCopy() {
        let off = WatchLibraryDigest(hikes: [], sentAt: Fixture.at(10), junctionWarningsEnabled: false)
        let on = WatchLibraryDigest(
            hikes: [],
            sentAt: Fixture.at(20),
            junctionWarningsEnabled: true,
            sentHikes: [Fixture.row(Fixture.trailA), Fixture.row(Fixture.trailB)]
        )
        let kept = [Fixture.trailA]
        let asked = WatchSentTrailShelf.trailsToAsk(under: on, replacing: off, keeping: kept)
        #expect(asked == [Fixture.trailA, Fixture.trailB])
        // Already on, or at an activation: only what is missing.
        #expect(WatchSentTrailShelf.trailsToAsk(under: on, replacing: on, keeping: kept) == [Fixture.trailB])
        #expect(WatchSentTrailShelf.trailsToAsk(under: on, replacing: nil, keeping: kept) == [Fixture.trailB])
    }

    // MARK: Opening

    @Test("opening a sent trail draws the copy kept, whatever other trail is held")
    func copyKeptReplacesAnotherTrail() {
        let kept = Fixture.package(Fixture.trailA, at: 10)
        #expect(WatchSentTrailShelf.takes(kept, over: nil))
        #expect(WatchSentTrailShelf.takes(kept, over: Fixture.package(Fixture.trailB, at: 20)))
    }

    @Test("opening a sent trail keeps the copy held when it is the same read or a later one")
    func heldCopyStandsUnlessOlderAndDifferent() {
        let held = Fixture.package(Fixture.trailA, at: 20)
        #expect(!WatchSentTrailShelf.takes(Fixture.package(Fixture.trailA, at: 10, title: "Edited"), over: held))
        // A later read of the very same trail: nothing to draw again.
        #expect(!WatchSentTrailShelf.takes(Fixture.package(Fixture.trailA, at: 30), over: held))
        #expect(WatchSentTrailShelf.takes(Fixture.package(Fixture.trailA, at: 30, title: "Edited"), over: held))
    }

    // MARK: Arriving

    @Test("a sent trail arriving is drawn at once only if it is the trail the hiker opened")
    func arrivingSentTrailReplacesOnlyTheWantedTrail() {
        var selection = WatchTrailSelection()
        let held = Fixture.package(Fixture.trailB, at: 10)
        selection.select(Fixture.trailB, holding: held)
        #expect(!selection.takesSent(Fixture.package(Fixture.trailA, at: 20), replacing: held))

        selection.select(Fixture.trailA, holding: held)
        #expect(selection.takesSent(Fixture.package(Fixture.trailA, at: 20), replacing: held))
        // Nothing opened yet in this process: it waits on the watch.
        #expect(!WatchTrailSelection().takesSent(Fixture.package(Fixture.trailA, at: 20), replacing: nil))
    }

    @Test("an answer to the request made before a sent trail was drawn does not put an older read back")
    func olderAnswerAfterASentTrailIsDropped() {
        var selection = WatchTrailSelection()
        let request = selection.select(Fixture.trailA)
        let sent = Fixture.package(Fixture.trailA, at: 20, title: "Edited")
        #expect(selection.takesSent(sent, replacing: nil))

        #expect(!selection.accepts(Fixture.package(Fixture.trailA, at: 10, requestID: request.id), replacing: sent))
        #expect(selection.accepts(Fixture.package(Fixture.trailA, at: 30, requestID: request.id), replacing: sent))
    }

    // MARK: The list

    @Test("a sent trail is listed apart from the newest, and never twice")
    func sentTrailsAreListedOnce() {
        let library = WatchLibraryDigest(
            hikes: [Fixture.row(Fixture.trailB), Fixture.row(Fixture.trailA)],
            sentAt: Fixture.at(10),
            sentHikes: [Fixture.row(Fixture.trailC), Fixture.row(Fixture.trailA)]
        )
        #expect(library.sent.map(\.id) == [Fixture.trailC, Fixture.trailA])
        #expect(library.unsentHikes.map(\.id) == [Fixture.trailB])
        #expect(library.isSent(Fixture.trailC))
        #expect(!library.isSent(Fixture.trailB))
        #expect(WatchLibraryDigest(hikes: [Fixture.row(Fixture.trailB)]).sent.isEmpty)
    }

    @Test("a new library re-asks for a trail it lists only as sent")
    func digestRefreshesASentTrail() {
        var selection = WatchTrailSelection()
        selection.select(Fixture.trailC)
        let library = Fixture.library(sent: [Fixture.trailC], at: 10)
        #expect(selection.refreshTarget(holding: Fixture.package(Fixture.trailC, at: 5), in: library) == Fixture.trailC)
    }

    enum Fixture {
        static let trailA = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA") ?? UUID()
        static let trailB = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB") ?? UUID()
        static let trailC = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC") ?? UUID()
        static let epoch = Date(timeIntervalSince1970: 1_700_000_000)

        static func at(_ seconds: TimeInterval) -> Date {
            epoch.addingTimeInterval(seconds)
        }

        static func row(_ id: UUID) -> SharedHikeSummary {
            SharedHikeSummary(id: id, name: "Trail", date: epoch, distanceMeters: 8420.5)
        }

        /// A library listing `sent` as sent and nothing among the newest,
        /// which is a library whose newest are all other hikes.
        static func library(sent: [UUID], at seconds: TimeInterval) -> WatchLibraryDigest {
            WatchLibraryDigest(hikes: [], sentAt: at(seconds), sentHikes: sent.map(row))
        }

        static func package(
            _ hikeID: UUID,
            at seconds: TimeInterval,
            title: String = "Thumsee Loop",
            requestID: UUID = UUID()
        ) -> WatchTrailPackage {
            WatchTrailPackage(
                hikeID: hikeID,
                title: title,
                tintHex: "#2E7D32",
                totalDistanceMeters: 8420.5,
                points: [
                    WatchTrailPoint(latitude: 47.6961, longitude: 12.8543),
                    WatchTrailPoint(latitude: 47.6972, longitude: 12.8559),
                ],
                sentAt: at(seconds),
                requestID: requestID
            )
        }
    }
}

// swiftlint:enable no_magic_numbers
