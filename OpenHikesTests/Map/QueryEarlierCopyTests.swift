//
//  QueryEarlierCopyTests.swift
//  OpenHikesTests
//
//  What the hikes list's order capsule leans on. A pass of the list that
//  leaves the capsule as it was keeps the capsule from an earlier pass, binding
//  and all (`SortMenu+Equatable.swift`), and choosing an order writes through
//  that binding, whose setter asks the list's `@Query` whether a hand-made
//  order is in force and clears it. So a copy of the list from an earlier pass
//  has to read the hikes as they are now: one added since is among them, and
//  one deleted since is not.
//
//  The answer is SwiftData's rather than the app's, so it is measured on a
//  hosted hierarchy, as `SheetQueryIsolationTests` measures what a query wakes.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

/// The reads of each copy of the probe kept: its first pass's and its latest.
@MainActor
private final class CopyReads {
    var first: (() -> [UUID])?
    var latest: (() -> [UUID])?
}

/// A view holding the hikes list's query, which hands out a read of its
/// hikes made through the copy of itself each pass ran on, as a binding the
/// list builds in a pass reads them.
private struct QueryCopyProbe: View {
    let reads: CopyReads
    @Query(sort: \Hike.date, order: .reverse) private var hikes: [Hike]

    var body: some View {
        let copy = self
        let read = { copy.hikes.map(\.id) }
        if reads.first == nil { reads.first = read }
        reads.latest = read
        return Text(verbatim: "\(hikes.count)")
    }
}

@MainActor
@Suite("A query read through an earlier copy of its view")
struct QueryEarlierCopyTests {
    @Test("reads the hikes as they are now, not as they were on its pass")
    func readsTheHikesAsTheyAreNow() async throws {
        let container = try Fixture.modelContainer()
        let context = container.mainContext
        let first = Fixture.hike(in: context, title: "First")
        try context.save()
        let reads = CopyReads()
        let window = try HostedWindow(QueryCopyProbe(reads: reads).modelContainer(container))
        defer { window.dismiss() }
        await window.settle(until: "the probe's first pass") { reads.first?() == [first.id] }

        let second = Fixture.hike(in: context, title: "Second")
        second.date = first.date.addingTimeInterval(60)
        try context.save()
        await window.settle(until: "a pass that reads the added hike") {
            reads.latest?() == [second.id, first.id]
        }
        #expect(reads.first?() == [second.id, first.id], "a hike added since is among them")

        context.delete(first)
        try context.save()
        await window.settle(until: "a pass that has lost the deleted hike") { reads.latest?() == [second.id] }
        #expect(reads.first?() == [second.id], "a hike deleted since is not")
    }
}
