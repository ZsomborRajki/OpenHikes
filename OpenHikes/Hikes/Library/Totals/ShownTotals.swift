//
//  ShownTotals.swift
//  OpenHikes
//
//  The figures *Totals* shows, kept true to the library for as long as the
//  screen is up (#1704).
//
//  The screen used to sum the library once, as it opened. A hike or a walk
//  can reach the library while it stays up, an import from the hiker's other
//  device or a recording stopped from the watch or Siri, or leave it, and
//  the figures, the empty state and the records' links went on describing
//  the library as it was until the screen was opened again.
//
//  ## When the library is summed again
//
//  A sum reads every route in the library (`LibraryTotalsSweep`), so it is
//  not made for every save. The saves that wake the screen's task are the
//  Hikes store's, as they wake the library's lines (`StoreSaves`); a save of
//  the device-local store, a tile claim or the walk in progress, does not,
//  once a listed row has named the Hikes store. Each wake lists the rows
//  the figures are summed from, every finished hike and every walk, by
//  identifier alone and off the main actor, and sums again only when:
//  - the list is not the one the figures were summed from: a hike or a walk
//    added or removed, by any context, or a recording's draft finished;
//  - one of those rows was saved since the last look: by the main context,
//    which its `didSave` names (`RowsSavedHere`), or by an import, which the
//    store's history names. History names the row and not the column, for
//    the reason `StoreHistoryCheck` gives, so a new colour or a photo on a
//    counted hike costs a sum as a rename or an edited line does.
//  A place, and a recording's draft until it is finished, cost a listing and
//  no sum.
//
//  The rows the figures were summed from are the ones the sum read, never
//  the listing that decided to sum. The sum reads the store in a context of
//  its own, after the listing: a hike saved between the two, then deleted
//  before the next pass lists, is in neither listing, yet the figures
//  counted it, and only the sum's own rows say so.
//
//  Wakes that come while a pass runs are gathered into one, so a burst of
//  saves, an import of many hikes, costs a sum or two. A sum shows the
//  library as it read it, and a save made meanwhile is answered by the next
//  pass. The figures on screen stay up while a sum runs, and a sum that
//  finds what they already say redraws nothing.
//
//  ## A sum or a listing that fails
//
//  A failed sum shows the failure, with *Try Again*, rather than the figures
//  before it: nothing is summed from half a read, and figures from an
//  earlier read are not left up as if they were this one's. It is owed, so
//  the next wake sums again, whatever it was for. A listing that fails
//  cannot say nothing changed, so that pass sums. Neither asks for a pass of
//  its own: a failure that holds costs nothing between saves.
//

import Foundation
import Observation
import OpenHikesData
import os
import SwiftData
import Synchronization

/// The figures *Totals* shows — see the file header.
@MainActor
@Observable
final class ShownTotals {
    /// The figures, with the rows they were summed from, named as
    /// ``listRows(in:)`` names them.
    nonisolated struct Sum: Sendable {
        let totals: LibraryTotals
        let rows: Set<PersistentIdentifier>
    }

    /// How the library is summed: ``sum(_:asOf:calendar:)``, or a stand-in a
    /// suite counts or fails.
    typealias Summing = @concurrent @Sendable (ModelContainer, Date, Calendar) async throws -> Sum
    /// How the rows the figures are summed from are listed: ``listRows(in:)``.
    typealias Listing = @concurrent @Sendable (ModelContainer) async throws -> Set<PersistentIdentifier>

    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "LibraryTotals")

    /// The figures as last summed: `nil` until a sum lands, and after one
    /// that failed.
    private(set) var totals: LibraryTotals?
    /// Whether the last sum failed, which the screen says with *Try Again*.
    private(set) var couldNotRead = false

    /// How many sums have begun. A seam, so "summed nothing" is a number.
    @ObservationIgnored private(set) var sums = 0
    /// How many of the store's wakes the passes so far have answered: as many
    /// as there had been when the last pass to finish began. A seam: a pass
    /// that sums nothing looks like no pass at all.
    @ObservationIgnored private(set) var answeredWakes = 0
    /// What wakes the follow under way, if any.
    @ObservationIgnored private var currentSaves: StoreSaves?

    /// How many times the follow under way has been woken, the first pass
    /// included: see ``StoreSaves/wakes``.
    var wakes: Int { currentSaves?.wakes ?? 0 }

    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``RouteStyle``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Keeps ``totals`` true to the library in `container` for as long as the
    /// calling task runs: summed at once, then again each time a pass finds
    /// that what was summed has changed. See the file header.
    ///
    /// - Parameters:
    ///   - calendar: The calendar the years and months are the hiker's in.
    ///   - summing: How the library is summed. A seam.
    ///   - listing: How the rows the figures are summed from are listed. A seam.
    ///   - checking: How the store's history is read. A seam.
    func follow(
        in container: ModelContainer,
        calendar: Calendar,
        summing: Summing = ShownTotals.sum,
        listing: Listing = ShownTotals.listRows,
        checking: @escaping StoreHistoryCheck.Making = StoreHistoryCheck.answer
    ) async {
        let saves = StoreSaves(in: container, checking: checking)
        let savedHere = RowsSavedHere(by: container.mainContext, of: [Hike.self, HikeWalk.self], waking: saves)
        currentSaves = saves
        defer { if currentSaves === saves { currentSaves = nil } }
        // The rows the figures on screen were summed from, as the sum read
        // them (see the file header), and whether the next pass sums whatever
        // it finds: the first does, and so does any after a sum that failed.
        var summed: Set<PersistentIdentifier> = []
        var isOwed = true
        for await _ in saves.changes {
            let woken = saves.wakes
            var listed: Set<PersistentIdentifier> = []
            var isListed = true
            do {
                listed = try await listing(container)
            } catch {
                Self.logger.error(
                    "The library could not be listed for its totals: \(error.localizedDescription, privacy: .public)"
                )
                isListed = false
            }
            guard !Task.isCancelled else { return }
            saves.watch(store: listed.lazy.compactMap(\.storeIdentifier).first)
            var saved = savedHere.take()
            saved.formUnion(await saves.savedRows(among: listed))
            guard !Task.isCancelled else { return }
            if isOwed || !isListed || listed != summed || !saved.isDisjoint(with: listed) {
                let sum = await showSum(of: container, calendar: calendar, using: summing)
                guard !Task.isCancelled else { return }
                summed = sum?.rows ?? []
                isOwed = sum == nil
            }
            answeredWakes = woken
        }
    }

    /// Replaces the figures with a fresh sum, or with the failure. Answers
    /// the sum, or `nil` when the figures are not this sum's.
    private func showSum(of container: ModelContainer, calendar: Calendar, using summing: Summing) async -> Sum? {
        sums += 1
        couldNotRead = false
        do {
            let sum = try await summing(container, .now, calendar)
            try Task.checkCancellation()
            totals = sum.totals
            return sum
        } catch {
            guard !Task.isCancelled else { return nil }
            Self.logger.error(
                "The library could not be read for its totals: \(error.localizedDescription, privacy: .public)"
            )
            totals = nil
            couldNotRead = true
            return nil
        }
    }
}

// MARK: - Reading the store

nonisolated extension ShownTotals {
    /// The library's figures as of `date`, read and counted off the main
    /// actor — see ``LibraryTotalsSweep/totals(from:asOf:calendar:using:)`` —
    /// with the rows its fetches returned.
    @concurrent
    static func sum(_ container: ModelContainer, asOf date: Date, calendar: Calendar) async throws -> Sum {
        let read = RowsRead()
        let totals = try await LibraryTotalsSweep.totals(
            from: container,
            asOf: date,
            calendar: calendar,
            using: read.noting(.store)
        )
        return Sum(totals: totals, rows: read.rows)
    }

    /// Every row the figures are summed from: every finished hike, and every
    /// walk. Identifiers alone, so no route is read: a recording's draft is
    /// left out, as the sum leaves it out, and comes in as it is finished.
    @concurrent
    static func listRows(in container: ModelContainer) async throws -> Set<PersistentIdentifier> {
        assertOffMainThread("Listing the library for its totals must stay off the main thread")
        let context = ModelContext(container)
        let hikes = try context.fetchIdentifiers(FetchDescriptor<Hike>(predicate: #Predicate { !$0.isRecording }))
        let walks = try context.fetchIdentifiers(FetchDescriptor<HikeWalk>())
        return Set(hikes).union(walks)
    }
}

/// The rows a sum's fetches returned, noted as the sweep makes them.
nonisolated private final class RowsRead: Sendable {
    private let noted = Mutex<Set<PersistentIdentifier>>([])

    var rows: Set<PersistentIdentifier> { noted.withLock { $0 } }

    /// `reads`, noting what each returns as ``ShownTotals/listRows(in:)``
    /// would list it: every walk, and every hike but a recording's draft,
    /// which the sum leaves out too.
    func noting(_ reads: LibraryTotalsSweep.Reads) -> LibraryTotalsSweep.Reads {
        LibraryTotalsSweep.Reads(
            hikes: { [self] context in
                let hikes = try reads.hikes(context)
                note(hikes.filter { !$0.isRecording }.map(\.persistentModelID))
                return hikes
            },
            walks: { [self] context in
                let walks = try reads.walks(context)
                note(walks.map(\.persistentModelID))
                return walks
            }
        )
    }

    private func note(_ ids: [PersistentIdentifier]) {
        noted.withLock { $0.formUnion(ids) }
    }
}
