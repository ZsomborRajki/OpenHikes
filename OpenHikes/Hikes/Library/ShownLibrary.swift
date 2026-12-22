//
//  ShownLibrary.swift
//  OpenHikes
//
//  Something read from every finished hike and every walk, kept true to the
//  library for as long as a screen follows it: *Totals*' figures
//  (``LibraryTotals``) and the *History* list's activities
//  (``LibraryHistory``). One class, so the two screens cannot come to
//  disagree about a save.
//
//  A hike or a walk can reach the library while a screen is up, an import
//  from the hiker's other device or a recording stopped from the watch or
//  Siri, or leave it, and the screen has to say so.
//
//  ## When the library is read again
//
//  A read walks every route in the library (`LibraryTotalsSweep`), so it is
//  not made for every save. The saves that wake the screen's task are the
//  Hikes store's, as they wake the library's lines (`StoreSaves`); a save of
//  the device-local store, a tile claim or the walk in progress, does not,
//  once a listed row has named the Hikes store. Each wake lists the rows a
//  read is made from, every finished hike and every walk, by identifier
//  alone and off the main actor, and reads again only when:
//  - the list is not the one the value was read from: a hike or a walk added
//    or removed, by any context, or a recording's draft finished;
//  - one of those rows was saved since the last look: by the main context,
//    which its `didSave` names (`RowsSavedHere`), or by an import, which the
//    store's history names. History names the row and not the column, for
//    the reason `StoreHistoryCheck` gives, so a new colour or a photo on a
//    counted hike costs a read as a rename or an edited line does.
//  A place, and a recording's draft until it is finished, cost a listing and
//  no read.
//
//  The rows a value was read from are the ones the read fetched, never the
//  listing that decided to read. The read opens the store in a context of
//  its own, after the listing: a hike saved between the two, then deleted
//  before the next pass lists, is in neither listing, yet the value counted
//  it, and only the read's own rows say so.
//
//  Wakes that come while a pass runs are gathered into one, so a burst of
//  saves, an import of many hikes, costs a read or two. A read shows the
//  library as it found it, and a save made meanwhile is answered by the next
//  pass. The value on screen stays up while a read runs, and a read that
//  finds the same redraws nothing. It is kept when a follow ends, so a list
//  that comes back is as it was, and is then read again.
//
//  ## A read or a listing that fails
//
//  A failed read shows the failure, with *Try Again*, rather than the value
//  before it: nothing is made from half a read, and an earlier one is not
//  left up as if it were this one's. It is owed, so the next wake reads
//  again, whatever it was for. A listing that fails cannot say nothing
//  changed, so that pass reads. Neither asks for a pass of its own: a
//  failure that holds costs nothing between saves.
//
//  ## Two follows at once
//
//  One history is followed by every list that shows it, and for a moment
//  there are two. A rotation builds the sheet's replacement before it takes
//  the old one down, so the new list's follow begins while the old one's is
//  still running, perhaps in the middle of a read it began before a save.
//  Landing afterwards, that read would put the library as it was back over
//  the new list's, and nothing would read again until the next save.
//
//  So only the follow that began last shows what it reads, the value and the
//  failure alike. One that began before it reads nothing while it is not the
//  one showing, and owes a read for it. Should the last one end first, the
//  one before it shows again, and is woken to make the read it owes.
//

import Foundation
import Observation
import OpenHikesData
import os
import SwiftData

nonisolated private let logger = Logger(subsystem: "OpenHikes", category: "ShownLibrary")

/// What a screen shows of the whole library — see the file header.
@MainActor
@Observable
final class ShownLibrary<Value: Equatable & Sendable> {
    /// A value, with the rows it was read from, named as
    /// ``LibraryTotalsSweep/listRows(in:)`` names them.
    typealias Read = (value: Value, rows: Set<PersistentIdentifier>)
    /// How the library is read, or a stand-in a suite counts or fails.
    typealias Reading = @concurrent @Sendable (ModelContainer, Date, Calendar) async throws -> Read
    /// How the rows a read is made from are listed.
    typealias Listing = @concurrent @Sendable (ModelContainer) async throws -> Set<PersistentIdentifier>

    /// The value as last read: `nil` until a read lands, and after one that
    /// failed.
    private(set) var value: Value?
    /// Whether the last read failed, which the screen says with *Try Again*.
    private(set) var couldNotRead = false

    /// How many reads have begun. A seam, so "read nothing" is a number.
    @ObservationIgnored private(set) var reads = 0
    /// How many of the store's wakes the passes so far have answered: as many
    /// as there had been when the last pass to finish began. A seam: a pass
    /// that reads nothing looks like no pass at all.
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

    /// Keeps ``value`` true to the library in `container` for as long as the
    /// calling task runs: read at once, then again each time a pass finds
    /// that what was read has changed. See the file header.
    ///
    /// - Parameters:
    ///   - calendar: The calendar the years and months are the hiker's in.
    ///   - reading: How the library is read.
    ///   - listing: How the rows a read is made from are listed. A seam.
    ///   - checking: How the store's history is read. A seam.
    func follow(
        in container: ModelContainer,
        calendar: Calendar,
        reading: Reading,
        listing: Listing = LibraryTotalsSweep.listRows,
        checking: @escaping StoreHistoryCheck.Making = StoreHistoryCheck.answer
    ) async {
        let saves = StoreSaves(in: container, checking: checking)
        let savedHere = RowsSavedHere(by: container.mainContext, of: [Hike.self, HikeWalk.self], waking: saves)
        follows.append(saves)
        defer { end(saves) }
        // This follow's last read. `nil` while one is owed, whatever the next
        // pass finds: before the first, and after one that was not shown.
        var shown: Read?
        for await _ in saves.changes {
            let woken = saves.wakes
            let listed = await rows(in: container, using: listing)
            guard !Task.isCancelled else { return }
            saves.watch(store: listed?.lazy.compactMap(\.storeIdentifier).first)
            var saved = savedHere.take()
            saved.formUnion(await saves.savedRows(among: listed ?? []))
            guard !Task.isCancelled else { return }
            if shown == nil || shown?.rows != listed || !saved.isDisjoint(with: listed ?? []) {
                shown = await show(container, calendar: calendar, using: reading, for: saves)
                guard !Task.isCancelled else { return }
            }
            if follows.last === saves { answeredWakes = woken }
        }
    }

    /// Takes `follow` off the follows under way. The one before it, if it
    /// was the one showing, shows again, and is woken for the read it owes.
    private func end(_ follow: StoreSaves) {
        let wasShowing = follows.last === follow
        follows.removeAll { $0 === follow }
        if wasShowing { follows.last?.wake() }
    }

    /// The rows a read would be made from now, or `nil` when they could not
    /// be listed, which an empty library is not.
    private func rows(
        in container: ModelContainer,
        using listing: Listing
    ) async -> Set<PersistentIdentifier>? { // swiftlint:disable:this discouraged_optional_collection
        do {
            return try await listing(container)
        } catch {
            logger.error("The library could not be listed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Replaces the value with a fresh read, or with the failure, for the
    /// follow that shows. Answers the read, or `nil` when the value is
    /// not this read's: it failed, its task was cancelled, or `follow` is not
    /// the one showing, before the read or by the time it landed.
    private func show(
        _ container: ModelContainer,
        calendar: Calendar,
        using reading: Reading,
        for follow: StoreSaves
    ) async -> Read? {
        guard follows.last === follow else { return nil }
        reads += 1
        // A read that follows a failure takes the failure down as it begins,
        // so *Try Again* is answered at once, by the wait.
        couldNotRead = false
        do {
            let read = try await reading(container, .now, calendar)
            try Task.checkCancellation()
            guard follows.last === follow else { return nil }
            // The same value again redraws nothing: it is `Equatable`, and
            // Observation lets such a write go.
            value = read.value
            return read
        } catch {
            guard !Task.isCancelled, follows.last === follow else { return nil }
            logger.error(
                """
                The library could not be read for \(String(describing: Value.self), privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            value = nil
            couldNotRead = true
            return nil
        }
    }
}

/// What a screen's follow is made for, and is begun again when it changes:
/// the hiker's calendar in their time zone, and each *Try Again*.
struct LibraryReadRequest: Hashable {
    let attempt: Int
    let calendar: Calendar

    init(attempt: Int, calendar: Calendar, timeZone: TimeZone) {
        self.attempt = attempt
        var calendar = calendar
        calendar.timeZone = timeZone
        self.calendar = calendar
    }
}

// MARK: - Reading the store

nonisolated extension LibraryTotals {
    /// The library's figures as of `date`, for ``ShownLibrary``.
    @concurrent
    static func read(
        _ container: ModelContainer,
        asOf date: Date,
        calendar: Calendar
    ) async throws -> ShownLibrary<Self>.Read {
        try await LibraryTotalsSweep.totals(from: container, asOf: date, calendar: calendar)
    }
}

nonisolated extension LibraryHistory {
    /// The library's history as of `date`, read and gathered off the main
    /// actor, for ``ShownLibrary``.
    @concurrent
    static func read(
        _ container: ModelContainer,
        asOf date: Date,
        calendar: Calendar
    ) async throws -> ShownLibrary<Self>.Read {
        let library = try await LibraryTotalsSweep.read(from: container)
        assertOffMainThread("Gathering the history weighs every walk against the clocks over its hours")
        return (Self(hikes: library.hikes, walks: library.walks, asOf: date, calendar: calendar), library.rows)
    }
}
