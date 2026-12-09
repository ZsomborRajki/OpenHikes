//
//  WatchSentHikesTests.swift
//  OpenHikesSharedTests
//
//  The phone's list of hikes the hiker sent to the watch (#1992): what a send
//  and a removal do to it, how many it keeps, and which rows the library then
//  carries — a hike the catalogue no longer holds is gone only when the
//  catalogue was read after it was sent.
//

import Foundation
@testable import OpenHikesShared
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Hikes sent to the watch")
struct WatchSentHikesTests {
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

    @Test("the list reads back as it was written")
    func roundTrips() throws {
        var sent = WatchSentHikes()
        sent.send(Fixture.row(Fixture.trailA), at: Fixture.at(10))
        let decoded = try JSONDecoder().decode(WatchSentHikes.self, from: JSONEncoder().encode(sent))
        #expect(decoded == sent)
    }

    enum Fixture {
        static let trailA = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA") ?? UUID()
        static let trailB = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB") ?? UUID()
        static let epoch = Date(timeIntervalSince1970: 1_700_000_000)

        static func at(_ seconds: TimeInterval) -> Date {
            epoch.addingTimeInterval(seconds)
        }

        static func row(_ id: UUID, name: String = "Thumsee Loop") -> SharedHikeSummary {
            SharedHikeSummary(id: id, name: name, date: epoch.addingTimeInterval(-86_400 * 400), distanceMeters: 8420.5)
        }
    }
}

// swiftlint:enable no_magic_numbers
