//
//  StoreSandbox.swift
//  OpenHikesTests
//
//  Both stores on disk, for a test that asks what a relaunch would find.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// A directory of the calling test's own, holding the two store files, with
/// every container scoped to the call that opens it.
///
/// Deliberately not in-memory: what these tests ask is what a relaunch would
/// find, and a download's record lives in the *second* store — the unmirrored
/// one ``HikeLocalState`` is in.
final class StoreSandbox {
    let directory: URL

    init() throws {
        directory = try Scratch.folder()
    }

    /// Opens the stores, hands `body` a context, and lets the container go
    /// again before returning. Whatever `body` needs afterwards it has to
    /// return as a value: a `Hike` handed out here would outlive its store.
    @MainActor
    func withStore<Result>(_ body: (ModelContext) async throws -> Result) async throws -> Result {
        let context = ModelContext(try Scratch.container(in: directory))
        return try await body(context)
    }

    /// The synchronous half, inside an `autoreleasepool` so the container is
    /// really gone when this returns: SwiftData hands back autoreleased
    /// objects, and a pool that drains at some later point of the runtime's
    /// choosing is a store still holding its files open when the next call
    /// opens them.
    @MainActor
    func withStore<Result>(_ body: (ModelContext) throws -> Result) throws -> Result {
        try autoreleasepool {
            let context = ModelContext(try Scratch.container(in: directory))
            return try body(context)
        }
    }
    /// A hike saved in the stores, by the id to find it by again.
    @MainActor
    func seedHike() throws -> UUID {
        try withStore { context in
            let hike = Fixture.hike(in: context)
            try context.save()
            return hike.id
        }
    }

    /// What a relaunch would find in the manifest of the hike `id`.
    @MainActor
    func committedCoverage(for id: UUID) throws -> [OfflineDownloadRecord] {
        try withStore { context in try Fixture.hike(id, in: context).offlineDownloads }
    }
}
