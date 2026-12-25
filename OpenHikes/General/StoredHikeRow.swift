//
//  StoredHikeRow.swift
//  OpenHikes
//
//  Whether the store still holds a hike's row. A deletion by another context,
//  as iCloud's import makes one, never reaches the `Hike` the main context
//  holds, so whoever goes on using that hike has to ask here.
//

import Foundation
import OpenHikesData
import os
import SwiftData

nonisolated enum StoredHikeRow: Sendable {
    case gone
    case there
    /// The store could not be read, which says nothing of the row: change
    /// nothing, and ask again later.
    case unread

    private static let logger = Logger(subsystem: "OpenHikes", category: "StoredHikeRow")

    /// How the row is asked for. A seam, so a suite can make it fail.
    typealias Fetching = @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?

    /// Asked in a context of its own, because the main one can go on holding a
    /// row that has gone.
    static func look(
        for row: PersistentIdentifier,
        in container: ModelContainer,
        fetching fetch: Fetching = SelectedLine.fetchHike
    ) -> Self {
        do {
            return try fetch(ModelContext(container), row) == nil ? .gone : .there
        } catch {
            logger.error("Could not look for a hike's row: \(error.publicLogText, privacy: .public)")
            return .unread
        }
    }

    /// The same, off the main actor.
    @concurrent
    static func lookOffMain(
        for row: PersistentIdentifier,
        in container: ModelContainer,
        fetching fetch: Fetching = SelectedLine.fetchHike
    ) async -> Self {
        assertOffMainThread("Looking for a hike's row must stay off the main thread")
        return look(for: row, in: container, fetching: fetch)
    }
}
