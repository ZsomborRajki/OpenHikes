//
//  HikeListOrderTests.swift
//  OpenHikesTests
//
//  What order the library comes out in, and what a drag does to it.
//
//  Driven through real `Hike` rows in an in-memory container rather than a
//  stand-in, because the positions are the thing under test and they do not
//  live on `Hike` at all — they are in the unmirrored `HikeLocalState` store,
//  reached through a passthrough. A fake would test the passthrough away.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("The order the library is drawn in")
struct HikeListOrderTests {
    @Test("with nothing dragged, the newest walk is first")
    func dateOrderByDefault() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)

        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil)

        #expect(arranged.map(\.title) == ["Newest", "Middle", "Oldest"])
        #expect(!HikeListOrder.isCustom(hikes))
    }

    @Test("a drag puts the row where it was dropped, and keeps it there")
    func aDragIsRemembered() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil)

        // The oldest walk, dragged to the top.
        HikeListOrder.move(arranged, from: IndexSet(integer: 2), to: 0)

        let after = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil)
        #expect(after.map(\.title) == ["Oldest", "Newest", "Middle"])
        #expect(HikeListOrder.isCustom(hikes))
    }

    @Test("the first drag gives every row a position, not just the one moved")
    func everyRowIsNumbered() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil)

        HikeListOrder.move(arranged, from: IndexSet(integer: 2), to: 0)

        // A list where only the dragged row has a number has no answer for
        // where the others go, which is what makes a second drag ambiguous.
        #expect(hikes.allSatisfy { $0.listOrder != nil })
        #expect(Set(hikes.compactMap(\.listOrder)) == [0, 1, 2])
    }

    @Test("a hike added after the ordering sorts above it, not under it")
    func aNewHikeArrivesAtTheTop() throws {
        let context = try Fixture.modelContext()
        var hikes = try makeHikes(in: context)
        HikeListOrder.move(HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil), from: IndexSet(integer: 2), to: 0)

        let fresh = Fixture.hike(in: context, title: "Just Walked") { $0.date = .now }
        hikes.append(fresh)

        // The alternative is a walk finishing into the far end of a long list,
        // which is where `nil` would land it if it sorted as "no position".
        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil)
        #expect(arranged.first?.title == "Just Walked")
    }

    @Test("the hike being walked is first whatever its position says")
    func theActiveHikeIsPinned() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        let arranged = HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil)
        HikeListOrder.move(arranged, from: IndexSet(integer: 2), to: 0)
        let last = try #require(hikes.first { $0.title == "Middle" })

        let pinned = HikeListOrder.arrangeAsStored(hikes, activeHikeID: last.id)

        #expect(pinned.first?.title == "Middle")
        // Pinned rather than renumbered: the position it holds is the one it
        // goes back to when the walk ends.
        #expect(last.listOrder == 2)
        #expect(HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil).last?.title == "Middle")
    }

    @Test("a drag while a hike is pinned leaves that hike its own place", arguments: [
        // The pinned row, the row dragged, where it is dropped, and the list once
        // the walk has ended. The rows are numbered as they are on screen.
        ("Oldest", 2, 1, ["Middle", "Newest", "Oldest"]),
        ("Middle", 2, 0, ["Oldest", "Newest", "Middle"]),
        // The dragged hike is the one it stood behind.
        ("Middle", 1, 3, ["Middle", "Oldest", "Newest"]),
    ])
    func aDragLeavesThePinnedHikeItsPlace(
        pinned: String, row: Int, destination: Int, afterTheWalk: [String]
    ) throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        let active = try #require(hikes.first { $0.title == pinned }).id

        HikeListOrder.move(
            HikeListOrder.arrangeAsStored(hikes, activeHikeID: active),
            from: IndexSet(integer: row),
            to: destination,
            pinning: active,
            over: HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil)
        )

        #expect(HikeListOrder.arrangeAsStored(hikes, activeHikeID: active).first?.title == pinned)
        #expect(HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil).map(\.title) == afterTheWalk)
    }

    @Test("resetting gives the list back to the date it was walked")
    func resetRestoresDateOrder() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        HikeListOrder.move(HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil), from: IndexSet(integer: 2), to: 0)

        try HikeListOrder.reset(in: context)

        #expect(!HikeListOrder.isCustom(hikes))
        #expect(HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil).map(\.title) == ["Newest", "Middle", "Oldest"])
    }

    /// With no hike on the list at all, as while signed out of iCloud, a sort can
    /// be picked all the same.
    @Test("resetting lets go of a missing hike's position, which would bring the order back with it")
    func resetForgetsAMissingHikesPosition() throws {
        let context = try Fixture.modelContext()
        let missing = HikeLocalState(hikeID: UUID())
        missing.listOrder = 0
        context.insert(missing)
        try context.save()

        try HikeListOrder.reset(in: context)

        #expect(missing.listOrder == nil)
    }

    @Test("a position left by a hike that is not in the list does not take it over")
    func aStrayPositionIsNotAnOrder() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        // The positions are read in one fetch of every sidecar that holds one,
        // so a row whose hike is gone — deleted on another device, say — is
        // in that fetch too. It says nothing about these hikes.
        let stray = HikeLocalState(hikeID: UUID())
        stray.listOrder = 0
        context.insert(stray)
        try context.save()

        #expect(!HikeListOrder.isCustom(hikes))
        #expect(HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil).map(\.title) == ["Newest", "Middle", "Oldest"])
    }

    @Test("positions read once for a pass arrange the list as a fresh read does")
    func positionsReadOnceArrangeTheSame() throws {
        let context = try Fixture.modelContext()
        let hikes = try makeHikes(in: context)
        let middle = try #require(hikes.first { $0.title == "Middle" })
        // The list reads the positions once and hands them to both the sort
        // bar and the rows, so that reading has to answer what each of them
        // used to ask the store for: under a sort, then in a hand-made order.
        // `Middle` is the hike under way, so it leads both times.
        func readOnce() -> [String] {
            let positions = HikeListOrder.positions(of: hikes)
            #expect(positions.isEmpty == !HikeListOrder.isCustom(hikes))
            return HikeListOrder.arrange(hikes, activeHikeID: middle.id, sort: .alphabetical, positions: positions)
                .map(\.title)
        }
        func readFresh() -> [String] {
            HikeListOrder.arrangeAsStored(hikes, activeHikeID: middle.id, sort: .alphabetical).map(\.title)
        }

        #expect(readOnce() == ["Middle", "Newest", "Oldest"])
        #expect(readOnce() == readFresh())

        HikeListOrder.move(HikeListOrder.arrangeAsStored(hikes, activeHikeID: nil), from: IndexSet(integer: 2), to: 0)
        #expect(HikeListOrder.isCustom(hikes))
        #expect(readOnce() == ["Middle", "Oldest", "Newest"])
        #expect(readOnce() == readFresh())
    }

    /// Three hikes a day apart, oldest last, which is the order the list draws
    /// them in before anybody touches it.
    private func makeHikes(in context: ModelContext) throws -> [Hike] {
        let day = TimeInterval(60 * 60 * 24)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let titles = ["Oldest", "Middle", "Newest"]
        let hikes = titles.enumerated().map { index, title in
            Fixture.hike(in: context, title: title) { hike in
                hike.date = start.addingTimeInterval(Double(index) * day)
            }
        }
        try context.save()
        return hikes
    }
}
