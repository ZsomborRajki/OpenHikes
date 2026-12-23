//
//  ShownLibrary.swift
//  OpenHikes
//
//  Something read from every finished hike and every walk, kept true to the
//  library for as long as a screen follows it. *Totals* and *History* share the
//  one class, so they cannot come to disagree about a save.
//
//  A read walks every route in the library, so it is not made for every save.
//  Each wake (`StoreSaves.swift`) lists the rows a read is made from, by
//  identifier alone, and reads again only when:
//
//  - the list is not the one the value was read from; or
//  - one of those rows was saved since the last look, by the main context
//    (`RowsSavedHere`) or by an import.
//
//  The rows a value was read from are the ones the read fetched, never the
//  listing's: a hike saved between the two and deleted before the next pass is
//  in neither listing, yet the value counted it.
//
//  A failed read shows the failure rather than the value before it, and stays
//  owed, so the next wake reads again whatever it was for. A listing that fails
//  cannot say nothing changed, so that pass reads. Neither asks for a pass of
//  its own.
//

import Foundation
import Observation
import OpenHikesData
import os
import SwiftData

nonisolated private let logger = Logger(subsystem: "OpenHikes", category: "ShownLibrary")

/// What a screen shows of the whole library.
///
/// Two lists can follow one of these at once: a rotation builds the sheet's
/// replacement before it takes the old one down. A read the old one began
/// before a save would then land over the new one's. So only the follow that
/// began last shows what it reads. One that began before it reads nothing
/// meanwhile, and should the last end first, it shows again and is woken for
/// the read it owes.
@MainActor
@Observable
final class ShownLibrary<Value: Equatable & Sendable> {
    /// A value, with the rows it was read from.
    typealias Read = (value: Value, rows: Set<PersistentIdentifier>)
    typealias Reading = @concurrent @Sendable (ModelContainer, Date, Calendar) async throws -> Read
    typealias Listing = @concurrent @Sendable (ModelContainer) async throws -> Set<PersistentIdentifier>

    /// `nil` until a read lands, and after one that failed. Kept when a follow
    /// ends, so a list that comes back is as it was until it is read again.
    private(set) var value: Value?
    /// Whether the last read failed, which the screen says with *Try Again*.
    private(set) var couldNotRead = false

    /// A seam, so that "read nothing" is a number.
    @ObservationIgnored private(set) var reads = 0
    /// How many of the store's wakes the passes so far have answered. A seam: a
    /// pass that reads nothing looks like no pass at all.
    @ObservationIgnored private(set) var answeredWakes = 0
    /// What wakes each follow under way, in the order they began.
    @ObservationIgnored private var follows: [StoreSaves] = []

    /// How many times the follow that shows has been woken
    /// (``StoreSaves/wakes``).
    var wakes: Int { follows.last?.wakes ?? 0 }

    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``RouteStyle``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Keeps ``value`` true to the library in `container` for as long as the
    /// calling task runs.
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
        // `nil` while a read is owed: before the first, and after one not
        // shown.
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

    /// Takes `follow` off the follows under way.
    private func end(_ follow: StoreSaves) {
        let wasShowing = follows.last === follow
        follows.removeAll { $0 === follow }
        if wasShowing { follows.last?.wake() }
    }

    /// `nil` when they could not be listed, which an empty library is not.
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

    /// Replaces the value with a fresh read, or with the failure. Answers `nil`
    /// when the value on screen is not this read's.
    private func show(
        _ container: ModelContainer,
        calendar: Calendar,
        using reading: Reading,
        for follow: StoreSaves
    ) async -> Read? {
        guard follows.last === follow else { return nil }
        reads += 1
        // As it begins, so *Try Again* is answered at once, by the wait.
        couldNotRead = false
        do {
            let read = try await reading(container, .now, calendar)
            try Task.checkCancellation()
            guard follows.last === follow else { return nil }
            // The same value again redraws nothing: Observation lets such a
            // write go.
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

/// What a screen's follow is made for, and is begun again when it changes.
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
