//
//  ShownHistory.swift
//  OpenHikes
//
//  Whether the library's list is showing *History*, and the history it
//  shows, kept true to the library while it is up.
//
//  ## The switch
//
//  ``isOn`` is the *History* button under the library's picker. It is off at
//  every launch, by the owner's decision: a hiker who opened the app to a
//  list without their trails in it would take the library for gone. It is
//  kept here, beside the sheet's path, and not in the list, so a rotation
//  that swaps the sheet for the side panel keeps the list it was showing.
//
//  ## The history
//
//  Read as *Totals* is, and for the same saves (``LibraryFollow``): at once
//  when the list comes up, then again whenever a hike or a walk it lists is
//  added, removed or saved. A read walks every route in the library, off
//  the main actor, so the first one takes a moment, and the list says so.
//
//  The history read last is kept when the switch goes off and while another
//  screen is over the list, so the list comes back as it was and is then
//  read again, without an empty moment between. A read that fails shows the
//  failure, never the history before it: see `ShownTotals.swift`, whose rule
//  it is.
//
//  ## Two lists at once
//
//  One history is followed by every list that shows it, and for a moment
//  there are two. A rotation builds the sheet's replacement before it takes
//  the old one down, so the new list's follow begins while the old one's is
//  still running, perhaps in the middle of a read it began before a save.
//  Landing afterwards, that read would put the library as it was back over
//  the new list's, and nothing would read again until the next save.
//
//  So only the follow that began last shows what it reads, the history and
//  the failure alike. One that began before it reads nothing while it is
//  not the one showing, and owes a read for it. Should the last one end
//  first, the one before it shows again, and is woken to make the read it
//  owes.
//

import Foundation
import Observation
import os
import SwiftData

/// The library's *History* — see the file header.
@MainActor
@Observable
final class ShownHistory {
    /// A history, with the rows it was read from, named as
    /// ``LibraryFollow/listRows(in:)`` names them.
    nonisolated struct Read: Sendable {
        let history: LibraryHistory
        let rows: Set<PersistentIdentifier>
    }

    /// How the library is read: ``read(_:asOf:calendar:)``, or a stand-in a
    /// suite counts or fails.
    typealias Reading = @concurrent @Sendable (ModelContainer, Date, Calendar) async throws -> Read

    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "LibraryHistory")

    /// Whether the library's list is the history. See the file header.
    var isOn = false
    /// The history as last read: `nil` until a read lands, and after one
    /// that failed.
    private(set) var history: LibraryHistory?
    /// Whether the last read failed, which the list says with *Try Again*.
    private(set) var couldNotRead = false

    /// How many reads have begun. A seam, so "read nothing" is a number.
    @ObservationIgnored private(set) var reads = 0
    /// How many of the store's wakes the passes so far have answered. A
    /// seam: a pass that reads nothing looks like no pass at all.
    @ObservationIgnored private(set) var answeredWakes = 0
    /// What wakes each follow under way, in the order they began. The last
    /// is the one that shows what it reads: see the file header.
    @ObservationIgnored private var follows: [StoreSaves] = []

    /// How many times the follow that shows has been woken, the first pass
    /// included: see ``StoreSaves/wakes``.
    var wakes: Int { follows.last?.wakes ?? 0 }

    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``RouteStyle``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Keeps ``history`` true to the library in `container` for as long as
    /// the calling task runs. See the file header.
    ///
    /// - Parameters:
    ///   - calendar: The calendar the months are the hiker's in.
    ///   - reading: How the library is read. A seam.
    ///   - listing: How the rows a history is read from are listed. A seam.
    ///   - checking: How the store's history is read. A seam.
    func follow(
        in container: ModelContainer,
        calendar: Calendar,
        reading: Reading = ShownHistory.read,
        listing: LibraryFollow.Listing = LibraryFollow.listRows,
        checking: @escaping StoreHistoryCheck.Making = StoreHistoryCheck.answer
    ) async {
        var followed: StoreSaves?
        defer { if let followed { end(followed) } }
        await LibraryFollow.run(in: container, listing: listing, checking: checking) { saves in
            followed = saves
            follows.append(saves)
        } answered: { woken in
            if isShowing(followed) { answeredWakes = woken }
        } read: {
            await show(container, calendar: calendar, using: reading, for: followed).map { .read($0.rows) } ?? .failed
        }
    }

    /// Whether `follow` is the one that shows what it reads: the last to
    /// begin of those still running.
    private func isShowing(_ follow: StoreSaves?) -> Bool {
        guard let follow else { return false }
        return follows.last === follow
    }

    /// Takes `follow` off the follows under way. The one before it, if it
    /// was the one showing, shows again, and is woken for the read it owes.
    private func end(_ follow: StoreSaves) {
        let wasShowing = isShowing(follow)
        follows.removeAll { $0 === follow }
        if wasShowing { follows.last?.wake() }
    }

    /// Replaces the history with a fresh read, or with the failure, for the
    /// follow that shows. Answers the read, or `nil` when the history is not
    /// this read's: it failed, its task was cancelled, or `follow` is not
    /// the one showing, before the read or by the time it landed.
    private func show(
        _ container: ModelContainer,
        calendar: Calendar,
        using reading: Reading,
        for follow: StoreSaves?
    ) async -> Read? {
        guard isShowing(follow) else { return nil }
        reads += 1
        // A read that follows a failure takes the failure down as it begins,
        // so *Try Again* is answered at once, by the wait.
        couldNotRead = false
        do {
            let read = try await reading(container, .now, calendar)
            try Task.checkCancellation()
            guard isShowing(follow) else { return nil }
            // The same history again redraws nothing: it is `Equatable`,
            // and Observation lets such a write go.
            history = read.history
            return read
        } catch {
            guard !Task.isCancelled, isShowing(follow) else { return nil }
            Self.logger.error(
                "The library could not be read for its history: \(error.localizedDescription, privacy: .public)"
            )
            history = nil
            couldNotRead = true
            return nil
        }
    }
}

// MARK: - Reading the store

nonisolated extension ShownHistory {
    /// The library's history as of `date`, read and gathered off the main
    /// actor, with the rows its fetches returned.
    @concurrent
    static func read(_ container: ModelContainer, asOf date: Date, calendar: Calendar) async throws -> Read {
        let noted = LibraryRowsRead()
        let library = try await LibraryTotalsSweep.read(from: container, using: noted.noting(.store))
        assertOffMainThread("Gathering the history weighs every walk against the clocks over its hours")
        let history = LibraryHistory(hikes: library.hikes, walks: library.walks, asOf: date, calendar: calendar)
        return Read(history: history, rows: noted.rows)
    }
}
