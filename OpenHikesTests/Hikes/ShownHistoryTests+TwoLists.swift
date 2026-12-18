//
//  ShownHistoryTests+TwoLists.swift
//  OpenHikesTests
//
//  Two lists following one history, as a rotation leaves for a moment: the
//  sheet's replacement is built before the old one is taken down, and the
//  old list's follow is still running, perhaps in a read it began before a
//  save. Only the follow that began last shows what it reads. See
//  `ShownHistory.swift`.
//
//  A read that landed late is told from one that never landed by the pass
//  after it: the follow lists the library again only once the read before
//  has been dealt with, so the outgoing list's second listing is the
//  barrier each of these waits on.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

extension ShownHistoryTests {
    /// The outgoing list reads a library of one hike and is held. A second
    /// hike is saved, the new list begins and shows both, and only then
    /// does the outgoing list's read land.
    private static func rotationOverAHeldRead(
        _ held: HeldHistoryReads,
        on stage: ShownHistoryStage
    ) async throws -> (outgoing: Task<Void, Never>, listings: CountedHistoryListings) {
        _ = Fixture.hike(in: stage.main, title: "First")
        try stage.main.save()
        let listings = CountedHistoryListings()
        let outgoing = stage.follow(reading: held.read, listing: listings.list)
        await settleDelegateHop(until: "the outgoing list's read holds the library as it was") { held.holding == 1 }

        _ = Fixture.hike(in: stage.main, title: "Second")
        try stage.main.save()
        stage.start()
        await settleDelegateHop(until: "the new list shows both hikes") { stage.shown.history?.count == 2 }
        return (outgoing, listings)
    }

    @Test("a read the outgoing list began before a save does not replace the new list's")
    func anOutgoingReadIsNotShown() async throws {
        let held = HeldHistoryReads()
        let stage = try ShownHistoryStage()
        let (outgoing, listings) = try await Self.rotationOverAHeldRead(held, on: stage)
        defer {
            outgoing.cancel()
            stage.stop()
            held.letGo()
        }
        let listed = listings.calls

        held.open()
        await settleDelegateHop(until: "the outgoing list has dealt with its read") { listings.calls > listed }
        #expect(stage.shown.history?.count == 2, "the library as it was is not put back")
        #expect(!stage.shown.couldNotRead)
    }

    @Test("a read the outgoing list fails does not take the new list's history down")
    func anOutgoingFailureIsNotShown() async throws {
        let held = HeldHistoryReads(failing: true)
        let stage = try ShownHistoryStage()
        let (outgoing, listings) = try await Self.rotationOverAHeldRead(held, on: stage)
        defer {
            outgoing.cancel()
            stage.stop()
            held.letGo()
        }
        let listed = listings.calls

        held.open()
        await settleDelegateHop(until: "the outgoing list has dealt with its read") { listings.calls > listed }
        #expect(stage.shown.history?.count == 2)
        #expect(!stage.shown.couldNotRead, "the failure was the outgoing list's, and nothing shows it")
    }

    /// The other order: the list that began last ends first. The one before
    /// it read nothing while it was not showing, and reads at once.
    @Test("the list before shows again when the one after it ends first, with the read it owes")
    func theEarlierListShowsAgain() async throws {
        let stage = try ShownHistoryStage()
        _ = Fixture.hike(in: stage.main, title: "First")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the first list shows the hike") { stage.shown.history?.count == 1 }

        let later = stage.follow()
        _ = Fixture.hike(in: stage.main, title: "Second")
        try stage.main.save()
        await settleDelegateHop(until: "the later list shows both") { stage.shown.history?.count == 2 }
        await stage.settle()
        let read = stage.shown.reads

        later.cancel()
        await later.value
        await settleDelegateHop(until: "the first list makes the read it owes") { stage.shown.reads == read + 1 }

        _ = Fixture.hike(in: stage.main, title: "Third")
        try stage.main.save()
        await settleDelegateHop(until: "the first list shows what it reads again") { stage.shown.history?.count == 3 }
    }
}

/// A read that takes the library as it stands and then waits to be let go
/// before it answers, or fails: a long library, read across a save.
nonisolated final class HeldHistoryReads: Sendable {
    private struct ReadFailure: Error {}

    private struct Gate {
        var isLetGo = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let gate = Mutex(Gate())
    private let fails: Bool

    /// How many reads have taken the library and are waiting.
    var holding: Int { gate.withLock { $0.waiting.count } }

    /// - Parameter failing: Whether a read fails once it is let go.
    init(failing: Bool = false) {
        fails = failing
    }

    @concurrent
    func read(_ container: ModelContainer, asOf date: Date, calendar: Calendar) async throws -> ShownHistory.Read {
        let read = try await ShownHistory.read(container, asOf: date, calendar: calendar)
        await withCheckedContinuation { continuation in
            let isLetGo = gate.withLock { gate in
                if !gate.isLetGo { gate.waiting.append(continuation) }
                return gate.isLetGo
            }
            if isLetGo { continuation.resume() }
        }
        if fails { throw ReadFailure() }
        return read
    }

    /// Lets the reads waiting now answer. One begun later is held in turn.
    func open() {
        let waiting = gate.withLock { gate in
            defer { gate.waiting = [] }
            return gate.waiting
        }
        waiting.forEach { $0.resume() }
    }

    /// Lets every read answer, now and from here on, so no task is left
    /// waiting when a test ends.
    func letGo() {
        gate.withLock { $0.isLetGo = true }
        open()
    }
}

/// The library's listing, counted: a follow lists once a pass, and only
/// once the pass before it is over.
nonisolated final class CountedHistoryListings: Sendable {
    private let count = Mutex(0)

    var calls: Int { count.withLock { $0 } }

    @concurrent
    func list(_ container: ModelContainer) async throws -> Set<PersistentIdentifier> {
        count.withLock { $0 += 1 }
        return try await LibraryFollow.listRows(in: container)
    }
}
