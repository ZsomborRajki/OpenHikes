//
//  LibraryFollow.swift
//  OpenHikes
//
//  The follow *Totals* and the *History* list share: something read from
//  every finished hike and every walk, kept true to the library for as long
//  as a task runs. `ShownTotals.swift` argues when the library is read
//  again, and for which saves it is not. This is the loop that decides it,
//  written once, so the two screens cannot come to disagree about a save.
//

import Foundation
import OpenHikesData
import os
import SwiftData
import Synchronization

/// The follow a screen about the whole library makes — see the file header.
@MainActor
enum LibraryFollow {
    /// How the rows a read is made from are listed: ``listRows(in:)``.
    typealias Listing = @concurrent @Sendable (ModelContainer) async throws -> Set<PersistentIdentifier>

    /// What a read of the library came to.
    enum Outcome {
        /// Not shown, so the next pass owes one whatever it finds.
        case failed
        /// Shown, from these rows.
        case read(Set<PersistentIdentifier>)
    }

    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "LibraryFollow")

    /// Reads the library at once, then again each time a pass finds that
    /// what was read has changed, until the calling task is cancelled.
    ///
    /// - Parameters:
    ///   - listing: How the rows a read is made from are listed. A seam.
    ///   - checking: How the store's history is read. A seam.
    ///   - began: Handed what wakes this follow, before its first pass.
    ///   - answered: Told, as a pass ends, how many of the store's wakes
    ///     there had been when it began.
    ///   - read: Reads the library and shows it, and says what that came
    ///     to.
    static func run(
        in container: ModelContainer,
        listing: Listing,
        checking: @escaping StoreHistoryCheck.Making,
        began: (StoreSaves) -> Void,
        answered: (Int) -> Void,
        read: () async -> Outcome
    ) async {
        let saves = StoreSaves(in: container, checking: checking)
        let savedHere = RowsSavedHere(by: container.mainContext, of: [Hike.self, HikeWalk.self], waking: saves)
        began(saves)
        // The rows what is on screen was read from, as the read itself made
        // them (see `ShownTotals.swift`), and whether the next pass reads
        // whatever it finds: the first does, and so does any after a read
        // that failed.
        var shown: Set<PersistentIdentifier> = []
        var isOwed = true
        for await _ in saves.changes {
            let woken = saves.wakes
            var listed: Set<PersistentIdentifier> = []
            var isListed = true
            do {
                listed = try await listing(container)
            } catch {
                logger.error("The library could not be listed: \(error.localizedDescription, privacy: .public)")
                isListed = false
            }
            guard !Task.isCancelled else { return }
            saves.watch(store: listed.lazy.compactMap(\.storeIdentifier).first)
            var saved = savedHere.take()
            saved.formUnion(await saves.savedRows(among: listed))
            guard !Task.isCancelled else { return }
            if isOwed || !isListed || listed != shown || !saved.isDisjoint(with: listed) {
                let outcome = await read()
                guard !Task.isCancelled else { return }
                switch outcome {
                case .failed:
                    shown = []
                    isOwed = true
                case .read(let rows):
                    shown = rows
                    isOwed = false
                }
            }
            answered(woken)
        }
    }
}

// MARK: - Reading the store

nonisolated extension LibraryFollow {
    /// Every row such a read is made from: every finished hike, and every
    /// walk. Identifiers alone, so no route is read: a recording's draft is
    /// left out, as the read leaves it out, and comes in as it is finished.
    @concurrent
    static func listRows(in container: ModelContainer) async throws -> Set<PersistentIdentifier> {
        assertOffMainThread("Listing the library must stay off the main thread")
        let context = ModelContext(container)
        let hikes = try context.fetchIdentifiers(FetchDescriptor<Hike>(predicate: #Predicate { !$0.isRecording }))
        let walks = try context.fetchIdentifiers(FetchDescriptor<HikeWalk>())
        return Set(hikes).union(walks)
    }
}

/// The rows a read's fetches returned, noted as the sweep makes them.
nonisolated final class LibraryRowsRead: Sendable {
    private let noted = Mutex<Set<PersistentIdentifier>>([])

    var rows: Set<PersistentIdentifier> { noted.withLock { $0 } }

    /// `reads`, noting what each returns as ``LibraryFollow/listRows(in:)``
    /// would list it: every walk, and every hike but a recording's draft,
    /// which the read leaves out too.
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
