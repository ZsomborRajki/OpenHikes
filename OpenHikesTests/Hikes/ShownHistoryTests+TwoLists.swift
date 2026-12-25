//
//  ShownHistoryTests+TwoLists.swift
//  OpenHikesTests
//
//  Two lists following one history, as a rotation leaves for a moment: the
//  sheet's replacement is built before the old one is taken down, and the
//  old list's follow is still running, perhaps in a read it began before a
//  save. Only the follow that began last shows what it reads. See
//  `ShownLibrary.swift`.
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
import Testing

extension ShownHistoryTests {
    /// The outgoing list reads a library of one hike and is held. A second
    /// hike is saved, the new list begins and shows both, and only then
    /// does the outgoing list's read land.
    private static func rotationOverAHeldRead(
        _ held: HeldLibraryReads<LibraryHistory>,
        on stage: ShownLibraryStage<LibraryHistory>
    ) async throws -> (outgoing: Task<Void, Never>, listings: CountedLibraryListings) {
        _ = Fixture.hike(in: stage.main, title: "First")
        try stage.main.save()
        let listings = CountedLibraryListings()
        let outgoing = stage.follow(reading: held.read, listing: listings.list)
        await settleDelegateHop(until: "the outgoing list's read holds the library as it was") {
            held.gate.waiting == 1
        }

        _ = Fixture.hike(in: stage.main, title: "Second")
        try stage.main.save()
        stage.start()
        await settleDelegateHop(until: "the new list shows both hikes") { stage.entries.count == 2 }
        return (outgoing, listings)
    }

    @Test("a read the outgoing list began before a save does not replace the new list's")
    func anOutgoingReadIsNotShown() async throws {
        let held = HeldLibraryReads(LibraryHistory.read)
        let stage = try ShownLibraryStage(reading: LibraryHistory.read)
        let (outgoing, listings) = try await Self.rotationOverAHeldRead(held, on: stage)
        defer {
            outgoing.cancel()
            stage.stop()
            held.gate.open()
        }
        let listed = listings.calls

        held.gate.release()
        await settleDelegateHop(until: "the outgoing list has dealt with its read") { listings.calls > listed }
        #expect(stage.entries.count == 2, "the library as it was is not put back")
        #expect(!stage.shown.couldNotRead)
    }

    @Test("a read the outgoing list fails does not take the new list's history down")
    func anOutgoingFailureIsNotShown() async throws {
        let held = HeldLibraryReads(LibraryHistory.read, failing: true)
        let stage = try ShownLibraryStage(reading: LibraryHistory.read)
        let (outgoing, listings) = try await Self.rotationOverAHeldRead(held, on: stage)
        defer {
            outgoing.cancel()
            stage.stop()
            held.gate.open()
        }
        let listed = listings.calls

        held.gate.release()
        await settleDelegateHop(until: "the outgoing list has dealt with its read") { listings.calls > listed }
        #expect(stage.entries.count == 2)
        #expect(!stage.shown.couldNotRead, "the failure was the outgoing list's, and nothing shows it")
    }

    /// The other order: the list that began last ends first. The one before
    /// it read nothing while it was not showing, and reads at once.
    @Test("the list before shows again when the one after it ends first, with the read it owes")
    func theEarlierListShowsAgain() async throws {
        let stage = try ShownLibraryStage(reading: LibraryHistory.read)
        _ = Fixture.hike(in: stage.main, title: "First")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the first list shows the hike") { stage.entries.count == 1 }

        let later = stage.follow(reading: LibraryHistory.read)
        _ = Fixture.hike(in: stage.main, title: "Second")
        try stage.main.save()
        await settleDelegateHop(until: "the later list shows both") { stage.entries.count == 2 }
        await stage.settle()
        let read = stage.shown.reads

        later.cancel()
        await later.value
        await settleDelegateHop(until: "the first list makes the read it owes") { stage.shown.reads == read + 1 }

        _ = Fixture.hike(in: stage.main, title: "Third")
        try stage.main.save()
        await settleDelegateHop(until: "the first list shows what it reads again") { stage.entries.count == 3 }
    }
}
