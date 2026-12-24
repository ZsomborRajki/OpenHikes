//
//  WatchSentHikesTests.swift
//  OpenHikesSharedTests
//
//  The phone's list of hikes the hiker sent to the watch: what a send and a
//  removal do to it, which rows the library then carries, and which trails it
//  still owes the watch.
//

import Foundation
@testable import OpenHikesShared
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Hikes sent to the watch")
struct WatchSentHikesTests {
    private typealias Fixture = WatchTrailFixture

    @Test("a send puts the hike first, and sending it again moves it rather than listing it twice")
    func sendPutsTheHikeFirst() {
        var sent = WatchSentHikes()
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(10))
        sent.send(Fixture.row(Fixture.trailB), at: Fixture.at(20))
        #expect(sent.entries.map(\.hike.id) == [Fixture.trailB, Fixture.trailA])

        sent.send(Fixture.row(Fixture.trailA, name: "Thumsee and Back"), at: Fixture.at(30))
        #expect(sent.entries.map(\.hike.id) == [Fixture.trailA, Fixture.trailB])
        #expect(sent.entries.first?.hike.name == "Thumsee and Back")
        #expect(sent.entries.first?.sentAt == Fixture.at(30))
    }

    @Test("at most the budget is kept, and the send longest ago is the one that goes")
    func listIsBounded() {
        var sent = WatchSentHikes()
        let ids = (0 ... WatchSentHikes.budget).map { _ in UUID() }
        for (offset, id) in ids.enumerated() {
            sent.send(Fixture.row(id), at: Fixture.at(TimeInterval(offset)))
        }
        #expect(sent.entries.count == WatchSentHikes.budget)
        #expect(!sent.contains(ids[0]))
        #expect(sent.entries.first?.hike.id == ids.last)
    }

    @Test("a removal takes the hike off, and says whether it was there")
    func removalTakesTheHikeOff() {
        var sent = WatchSentHikes()
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(10))
        let removed = sent.remove(Fixture.trailA)
        let again = sent.remove(Fixture.trailA)
        #expect(removed)
        #expect(!again)
        #expect(!sent.contains(Fixture.trailA))
    }

    @Test("the library names a sent hike as the catalogue names it now")
    func rowsTakeTheCatalogsName() {
        var sent = WatchSentHikes()
        sent.send(Fixture.row(Fixture.trailA, name: "Old name"), at: Fixture.at(10))
        let catalog = SharedHikeCatalog(
            hikes: [Fixture.row(Fixture.trailA, name: "New name")],
            writtenAt: Fixture.at(20)
        )
        #expect(sent.rows(in: catalog).map(\.name) == ["New name"])
    }

    @Test("a hike a catalogue read after the send does not hold is gone")
    func laterCatalogWithoutTheHikeDropsIt() {
        var sent = WatchSentHikes()
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(10))
        sent.send(Fixture.row(Fixture.trailB), at: Fixture.at(10))
        let catalog = SharedHikeCatalog(hikes: [Fixture.row(Fixture.trailB)], writtenAt: Fixture.at(20))
        #expect(sent.rows(in: catalog).map(\.id) == [Fixture.trailB])
    }

    @Test("a catalogue read before the send says nothing about a hike it lacks, so the row sent stands")
    func earlierCatalogKeepsTheRowSent() {
        var sent = WatchSentHikes()
        // Recorded this session: saved after the last sweep, sent since.
        sent.send(Fixture.row(Fixture.trailA, name: "This morning"), at: Fixture.at(20))
        let catalog = SharedHikeCatalog(hikes: [], writtenAt: Fixture.at(10))
        #expect(sent.rows(in: catalog).map(\.name) == ["This morning"])
        #expect(sent.rows(in: .empty).map(\.id) == [Fixture.trailA])
    }

    // MARK: The trail owed

    @Test("a send owes the watch its trail until the session takes a copy read since")
    func sendOwesItsTrail() {
        var sent = WatchSentHikes()
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(10))
        sent.send(Fixture.row(Fixture.trailB), at: Fixture.at(20))
        #expect(sent.trailsOwed == [Fixture.trailA, Fixture.trailB], "in the order they were sent")

        // A read from before this send belongs to an earlier one.
        sent.sessionTook(Self.copy(readAt: 5))
        #expect(sent.trailsOwed == [Fixture.trailA, Fixture.trailB])
        sent.sessionTook(Self.copy(readAt: 10))
        #expect(sent.trailsOwed == [Fixture.trailB])

        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(30))
        #expect(sent.trailsOwed == [Fixture.trailB, Fixture.trailA], "sent anew")
        sent.sessionTook(Self.copy(readAt: 31))
        #expect(sent.trailsOwed == [Fixture.trailB])
        sent.sessionTook(Self.copy(readAt: 12))
        #expect(sent.trailsOwed == [Fixture.trailB, Fixture.trailA], "the first send's read, finished last")
    }

    @Test("a copy that failed is owed again, and one this phone cancelled is not")
    func cancelledCopyIsToldFromAFailedOne() {
        var sent = WatchSentHikes()
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(10))
        sent.sessionTook(Self.copy(readAt: 11))
        sent.sessionTook(Self.copy(readAt: 20))
        sent.sessionLost(Self.copy(readAt: 11))
        #expect(sent.trailsOwed.isEmpty, "replaced by a later read, and cancelled")
        sent.sessionLost(Self.copy(readAt: 20))
        #expect(sent.trailsOwed == [Fixture.trailA])

        sent.sessionTook(Self.copy(readAt: 21))
        sent.remove(Fixture.trailA)
        sent.sessionLost(Self.copy(readAt: 21))
        #expect(sent.trailsOwed.isEmpty, "taken off")
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(30))
        sent.sessionTook(Self.copy(readAt: 31))
        sent.sessionLost(Self.copy(readAt: 21))
        #expect(sent.trailsOwed.isEmpty, "sent anew")
    }

    /// `JSONEncoder` keeps a date to its last bit, and the seconds since 1970
    /// beside a copy's bytes do not.
    @Test("a copy's stamp off the link is the one the stored list keeps")
    func stampSurvivesTheLinkAndTheList() throws {
        let readAt = Date(timeIntervalSinceReferenceDate: 820_000_000.0.nextUp)
        #expect(Date(timeIntervalSince1970: readAt.timeIntervalSince1970) != readAt, "a date that loses its last bit")
        var package = Fixture.package(Fixture.trailA, at: 0)
        package.sentAt = readAt
        var sent = WatchSentHikes()
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(10))
        sent.sessionTook(WatchSentTrailStamp(hikeID: Fixture.trailA, readAt: readAt))

        var stored = try JSONDecoder().decode(WatchSentHikes.self, from: JSONEncoder().encode(sent))
        #expect(stored == sent)
        #expect(stored.trailsOwed.isEmpty)
        stored.sessionLost(try #require(WatchLink.sentTrailStamp(in: WatchLink.message(sentTrail: package))))
        #expect(stored.trailsOwed == [Fixture.trailA])
    }

    @Test("a list version 1.8 stored is read, and each trail on it goes out once more")
    func listFromAnInstalledBuildIsRead() throws {
        let stored = """
        {"entries":[{"hike":{"id":"\(Fixture.trailA)","name":"Thumsee Loop","date":0,"distanceMeters":8420.5},\
        "sentAt":10,"owesTrail":false,"handedOverAt":12}]}
        """
        var sent = try JSONDecoder().decode(WatchSentHikes.self, from: Data(stored.utf8))
        #expect(sent.trailsOwed == [Fixture.trailA])
        sent.sessionTook(Self.copy(readAt: 11))
        #expect(sent.trailsOwed.isEmpty)
    }

    @Test("a watch lacking a sent trail is sent it again, unless a copy is on its way or was read since it asked")
    func requestFromAWatchLackingTheTrail() {
        var sent = WatchSentHikes()
        func isAnswered(askedUnder library: TimeInterval, at now: TimeInterval = 100, onItsWay: Bool = false) -> Bool {
            sent.answersRequest(
                for: Fixture.trailA,
                askedUnder: Fixture.at(library),
                at: Fixture.at(now),
                onItsWay: onItsWay
            )
        }
        #expect(!isAnswered(askedUnder: 10), "not on the list")
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(10))
        #expect(!isAnswered(askedUnder: 10, onItsWay: true), "being read")
        #expect(isAnswered(askedUnder: 10), "owed")

        sent.sessionTook(Self.copy(readAt: 11))
        #expect(!isAnswered(askedUnder: 10), "read since, and landed")
        #expect(!isAnswered(askedUnder: 13, onItsWay: true), "still queued")
        #expect(isAnswered(askedUnder: 13), "the watch still lacks it")
        sent.owe(Fixture.trailA)
        #expect(sent.trailsOwed == [Fixture.trailA])
    }

    @Test("a phone's clock set back leaves a trail owed or asked for again, never kept back")
    func clockSetBackErrsTowardsSending() {
        var sent = WatchSentHikes()
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(1000))
        // Set back between the send and its read.
        sent.sessionTook(Self.copy(readAt: 50))
        #expect(sent.trailsOwed == [Fixture.trailA])
        // And after the read: the library the watch asks under is the earlier.
        sent.sessionTook(Self.copy(readAt: 1001))
        #expect(sent.trailsOwed.isEmpty)
        #expect(sent.answersRequest(
            for: Fixture.trailA,
            askedUnder: Fixture.at(60),
            at: Fixture.at(61),
            onItsWay: false
        ))
        // Sent anew by the earlier clock, the read before it settles nothing.
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(70))
        #expect(sent.trailsOwed == [Fixture.trailA])
    }

    private static func copy(readAt seconds: TimeInterval) -> WatchSentTrailStamp {
        WatchSentTrailStamp(hikeID: Fixture.trailA, readAt: Fixture.at(seconds))
    }
}

private extension WatchTrailFixture {
    static func row(_ id: UUID, name: String = "Thumsee Loop") -> SharedHikeSummary {
        SharedHikeSummary(id: id, name: name, date: epoch.addingTimeInterval(-86_400 * 400), distanceMeters: 8420.5)
    }
}

// swiftlint:enable no_magic_numbers
