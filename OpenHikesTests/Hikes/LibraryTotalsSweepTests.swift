//
//  LibraryTotalsSweepTests.swift
//  OpenHikesTests
//
//  Reading the library for *Totals*: a fetch that fails is a failure, never
//  an empty library or half of one (#756).
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Library totals sweep")
struct LibraryTotalsSweepTests {
    private struct ReadFailure: Error {}

    private static let failingHikes: @Sendable (ModelContext) throws -> [Hike] = { _ in throw ReadFailure() }
    private static let failingWalks: @Sendable (ModelContext) throws -> [HikeWalk] = { _ in throw ReadFailure() }

    /// A library of one hike and one walk along it.
    private static func library() throws -> ModelContainer {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let hikeID = UUID()
        context.insert(Hike(title: "Ridge Loop", distanceMeters: 2000, id: hikeID))
        context.insert(
            HikeWalk(
                hikeID: hikeID,
                startedAt: .now,
                endedAt: .now.addingTimeInterval(3600),
                activeSeconds: 3000,
                coveredIntervals: [0, 1500],
                furthestDistanceMeters: 1500,
                routeDistanceMeters: 2000,
                endReason: .reachedEnd
            )
        )
        try context.save()
        return container
    }

    @Test("an empty library reads as empty, not as a failure")
    func emptyLibrary() async throws {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)

        let read = try await LibraryTotalsSweep.read(from: container)

        #expect(read.hikes.isEmpty)
        #expect(read.walks.isEmpty)
    }

    @Test("a readable library reads its hikes and walks")
    func readableLibrary() async throws {
        let read = try await LibraryTotalsSweep.read(from: Self.library())

        #expect(read.hikes.map(\.title) == ["Ridge Loop"])
        #expect(read.walks.map(\.coveredMeters) == [1500])
    }

    /// The row's own date is the day it was saved, or whatever a file's
    /// metadata said, and never when it was walked.
    @Test("a hike's own date places no outing: with no clock it is none, and with one it is at its start")
    func aHikesDatePlacesNothing() async throws {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let walkedAt = now.addingTimeInterval(-86_400)
        let route = [47.55, 47.57].map { RouteCoordinate(latitude: $0, longitude: 12.97) }
        context.insert(Hike(title: "No clock", distanceMeters: 2000, date: now, route: route))
        let clocked = route.enumerated().map { index, point in
            RouteCoordinate(
                latitude: point.latitude,
                longitude: point.longitude,
                timestamp: walkedAt.addingTimeInterval(Double(index) * 3600)
            )
        }
        context.insert(Hike(title: "Clocked", distanceMeters: 2000, date: now, route: clocked))
        try context.save()

        let read = try await LibraryTotalsSweep.outings(from: container, asOf: now)

        #expect(Set(read.hikes.map(\.title)) == ["No clock", "Clocked"])
        let clockedID = try #require(read.hikes.first { $0.title == "Clocked" }).hikeID
        #expect(read.outings.map(\.hikeID) == [clockedID])
        #expect(read.outings.map(\.date) == [walkedAt])
    }

    private static let hour: TimeInterval = 3600
    /// When ``track`` was walked, over an hour.
    private static let trackedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private static let track = [47.55, 47.57].enumerated().map { index, latitude in
        RouteCoordinate(
            latitude: latitude,
            longitude: 12.97,
            timestamp: trackedAt.addingTimeInterval(Double(index) * hour)
        )
    }

    /// What *Totals* counts and *History* lists of a read.
    private static func counted(
        _ read: (hikes: [LibraryHikeFacts], walks: [LibraryWalkFacts], rows: Set<PersistentIdentifier>),
        asOf date: Date = trackedAt
    ) -> (totals: LibraryTotals, listed: [LibraryHistory.Entry]) {
        let history = LibraryHistory(hikes: read.hikes, walks: read.walks, asOf: date, calendar: .current)
        return (
            LibraryTotals(hikes: read.hikes, walks: read.walks, asOf: date),
            history.months.flatMap(\.entries)
        )
    }

    /// A recording writes a walk of itself, so counting both would count it
    /// twice. The row still says when to read again: it can arrive after its
    /// hike, and be the hike's only clock.
    @Test("a recording counts once: its own walk is no outing, and is still a row the read was made from")
    func aRecordingsOwnWalkIsLeftOut() async throws {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let hike = Hike(title: "Recorded", distanceMeters: 2000, route: Self.track)
        context.insert(hike)
        let own = try #require(
            HikeWalk.recorded(
                hikeID: hike.id,
                startedAt: Self.trackedAt,
                endedAt: Self.trackedAt.addingTimeInterval(Self.hour),
                activeSeconds: Self.hour,
                routeLengthMeters: 2000,
                route: Self.track
            )
        )
        context.insert(own)
        try context.save()

        let read = try await LibraryTotalsSweep.read(from: container)
        #expect(read.walks.isEmpty)
        #expect(read.rows == [hike.persistentModelID, own.persistentModelID])
        #expect(try await LibraryTotalsSweep.listRows(in: container) == read.rows)

        let counted = Self.counted(read)
        #expect(counted.totals.allTime.outings == 1)
        #expect(counted.totals.allTime.distanceMeters == 2000)
        #expect(counted.listed.map(\.hikeID) == [hike.id])
        #expect(counted.listed.first?.walk == nil, "the row opens the hike")
    }

    /// Its stamps are its author's, so they count for nothing, and take
    /// nothing from the hiker's own walk along it, in those same hours or years
    /// after them.
    @Test(
        "a trail saved from the community is not walked, even with a clock, and a walk along it is",
        arguments: [0, 730 * 86_400] as [TimeInterval]
    )
    func aCommunityCopyCountsByItsWalksAlone(after seconds: TimeInterval) async throws {
        let walkedAt = Self.trackedAt.addingTimeInterval(seconds)
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let copy = Hike(title: "Saved", distanceMeters: 2000, route: Self.track)
        context.insert(copy)
        copy.importedFromListingID = "listing"
        try context.save()

        let unwalked = try await LibraryTotalsSweep.read(from: container)
        #expect(unwalked.hikes.map(\.clock) == [nil])
        #expect(Self.counted(unwalked, asOf: walkedAt).totals.allTime.outings == 0)
        #expect(Self.counted(unwalked, asOf: walkedAt).listed.isEmpty)

        let walk = HikeWalk(
            hikeID: copy.id,
            startedAt: walkedAt,
            endedAt: walkedAt.addingTimeInterval(Self.hour),
            activeSeconds: Self.hour,
            coveredIntervals: [0, 1500],
            furthestDistanceMeters: 1500,
            routeDistanceMeters: 2000,
            endReason: .ended,
            routeRevision: TrailWalkRecord.routeRevision(of: Self.track)
        )
        context.insert(walk)
        try context.save()

        let walked = Self.counted(try await LibraryTotalsSweep.read(from: container), asOf: walkedAt)
        #expect(walked.totals.allTime.outings == 1)
        #expect(walked.totals.thisYear.distanceMeters == 1500)
        #expect(walked.listed.map(\.walk?.id) == [walk.id])
    }

    private static func walk(of hikeID: UUID, covering meters: Double, along revision: String?) -> HikeWalk {
        HikeWalk(
            hikeID: hikeID,
            startedAt: .now,
            endedAt: .now.addingTimeInterval(3600),
            activeSeconds: 3000,
            coveredIntervals: [0, meters],
            furthestDistanceMeters: meters,
            routeDistanceMeters: 2000,
            endReason: .ended,
            routeRevision: revision
        )
    }

    /// The test the walk's own summary makes, so *Totals* does not credit a
    /// walk with the line its trail was redrawn to afterwards (#912). A walk
    /// whose trail is not there has nothing to have changed.
    @Test("a walk is told from one along a line its trail has been redrawn from since")
    func redrawnTrailsAreMarked() async throws {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let hike = Hike(
            title: "Drawn Ridge",
            distanceMeters: 2000,
            route: [
                RouteCoordinate(latitude: 47.55, longitude: 12.97, elevation: 600),
                RouteCoordinate(latitude: 47.57, longitude: 12.97, elevation: 900),
            ]
        )
        context.insert(hike)
        // Told apart by what each covered.
        context.insert(Self.walk(of: hike.id, covering: 100, along: TrailWalkRecord.routeRevision(of: hike.route)))
        context.insert(Self.walk(of: hike.id, covering: 200, along: "a line drawn before"))
        context.insert(Self.walk(of: hike.id, covering: 300, along: nil))
        context.insert(Self.walk(of: UUID(), covering: 400, along: nil))
        try context.save()

        let read = try await LibraryTotalsSweep.read(from: container)
        let changed = read.walks.sorted { $0.coveredMeters < $1.coveredMeters }.map(\.trailHasChanged)

        #expect(changed == [false, true, true, false])
    }

    /// The screen's figures and Siri's outings are counted off the main
    /// actor now (#1118), and are the same figures counting the read gives.
    @Test("the totals and outings counted off the main actor are the read's")
    func countedTotalsAreTheReads() async throws {
        let container = try Self.library()
        let date = Date.now.addingTimeInterval(7200)
        let read = try await LibraryTotalsSweep.read(from: container)

        let totals = try await LibraryTotalsSweep.totals(from: container, asOf: date, calendar: .current)
        let outings = try await LibraryTotalsSweep.outings(from: container, asOf: date)

        #expect(totals.value == LibraryTotals(hikes: read.hikes, walks: read.walks, asOf: date, calendar: .current))
        #expect(totals.value.allTime.outings == 1)
        #expect(outings.hikes == read.hikes)
        #expect(outings.outings == LibraryTotals.outings(hikes: read.hikes, walks: read.walks, asOf: date))
    }

    @Test("a failed fetch fails the totals rather than counting half a library")
    func countedTotalsFail() async throws {
        let container = try Self.library()
        let reads = LibraryTotalsSweep.Reads(hikes: LibraryTotalsSweep.Reads.store.hikes, walks: Self.failingWalks)

        await #expect(throws: ReadFailure.self) {
            try await LibraryTotalsSweep.totals(from: container, asOf: .now, calendar: .current, using: reads)
        }
        await #expect(throws: ReadFailure.self) {
            try await LibraryTotalsSweep.outings(from: container, asOf: .now, using: reads)
        }
    }

    @Test("a failed hike fetch fails the read")
    func hikeFetchFails() async throws {
        let container = try Self.library()
        let reads = LibraryTotalsSweep.Reads(hikes: Self.failingHikes, walks: LibraryTotalsSweep.Reads.store.walks)

        await #expect(throws: ReadFailure.self) {
            try await LibraryTotalsSweep.read(from: container, using: reads)
        }
    }

    @Test("a failed walk fetch fails the read rather than dropping the walks")
    func walkFetchFails() async throws {
        let container = try Self.library()
        let reads = LibraryTotalsSweep.Reads(hikes: LibraryTotalsSweep.Reads.store.hikes, walks: Self.failingWalks)

        await #expect(throws: ReadFailure.self) {
            try await LibraryTotalsSweep.read(from: container, using: reads)
        }
    }

    @Test("both fetches failing fails the read")
    func bothFetchesFail() async throws {
        let container = try Self.library()
        let reads = LibraryTotalsSweep.Reads(hikes: Self.failingHikes, walks: Self.failingWalks)

        await #expect(throws: ReadFailure.self) {
            try await LibraryTotalsSweep.read(from: container, using: reads)
        }
    }

    @Test("reading again after a failure sums the whole library")
    func retryAfterFailure() async throws {
        let container = try Self.library()
        let failing = LibraryTotalsSweep.Reads(hikes: LibraryTotalsSweep.Reads.store.hikes, walks: Self.failingWalks)
        await #expect(throws: ReadFailure.self) {
            try await LibraryTotalsSweep.read(from: container, using: failing)
        }

        let read = try await LibraryTotalsSweep.read(from: container)

        #expect(read.hikes.count == 1)
        #expect(read.walks.count == 1)
    }
}
