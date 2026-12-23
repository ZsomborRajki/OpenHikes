//
//  HikePhotoSearchPlan+SourceRead.swift
//  OpenHikes
//
//  Where both photo searches read what their plan is built from.
//
//  The read is route-sized: `route` is decoded whole the first time a context
//  reads it, and a hike with finished walks hashes every point again to find
//  the walks along its line (``Hike/walkPhotoTimelines``). On the main actor
//  that was a stall of more than a frame. So only the row's identifier and its
//  container cross, and the read runs off the main actor in a context of its
//  own, whose `Hike` never leaves the call.
//
//  Such a context sees only what the hike's own context has saved. A hike with
//  unsaved edits is therefore read on its own actor, the one answer that cannot
//  leave the edit out. Every writer of a route or a walk saves at once, so that
//  is rare.
//

import Foundation
import OpenHikesData
import SwiftData

nonisolated extension HikePhotoSearchPlan {
    /// Nonisolated, because a release off the main actor would trap — see
    /// ``LocationManager``'s deinit. What a search reads its ``Source`` from: a
    /// hike named on its own actor, so that the reading itself can happen off
    /// it.
    enum SourceRead: Sendable {
        /// A row its context has saved, fetched by its identifier.
        case saved(PersistentIdentifier, in: ModelContainer)
        /// The values themselves, read off a row with unsaved edits.
        case unsaved(Source)
        /// A hike deleted here.
        case gone

        /// Names `hike` for a read from the store, or reads it here when it has
        /// unsaved edits.
        ///
        /// The hike's own flag rather than its context's: a walk is inserted
        /// through the relationship, which edits the hike too, and is never
        /// edited again. The context's would answer for every other row.
        ///
        /// Nothing is read off a hike that has left its store, whose line would
        /// trap — see ``Hike/hasLeftItsStore``.
        init(_ hike: Hike) {
            if hike.hasLeftItsStore {
                self = .gone
            } else if !hike.hasChanges, let container = hike.modelContext?.container {
                self = .saved(hike.persistentModelID, in: container)
            } else {
                self = .unsaved(hike.photoSearchSource)
            }
        }

        /// The values this read names, a saved row fetched through `fetch` into
        /// a context made here and dropped on return.
        ///
        /// `nil` for a row the store no longer holds or one deleted here. A
        /// fetch that fails throws instead, because a failure says nothing
        /// about the row.
        func source(fetch: (ModelContext, PersistentIdentifier) throws -> Hike?) rethrows -> Source? {
            switch self {
            case let .saved(id, container):
                guard let hike = try fetch(ModelContext(container), id) else { return nil }
                return hike.photoSearchSource
            case let .unsaved(source):
                return source
            case .gone:
                return nil
            }
        }

        /// The one row, by its persistent identifier: that names the very row
        /// the caller's context holds, and `Hike.id` has no uniqueness
        /// constraint to promise it.
        static func fetchHike(_ context: ModelContext, _ id: PersistentIdentifier) throws -> Hike? {
            var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.persistentModelID == id })
            descriptor.fetchLimit = 1
            return try context.fetch(descriptor).first
        }
    }
}
