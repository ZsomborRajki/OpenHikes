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
///
/// Both halves of that are about the same hazard. SwiftData keeps the SQLite
/// files open for as long as its container lives, and closing one is not
/// something a test can wait for: unlinking the files a moment too early has
/// libsqlite3 log `vnode unlinked while in use` for the store, its WAL and its
/// SHM, which is noise at best and a flaky suite under parallel execution at
/// worst. A `defer` cannot close that window either — a deferred block runs
/// while the test's own locals, and the contexts behind them, are still alive.
///
/// So each store is scoped to the call that opens it, and the files are never
/// removed *during* a run. They are cleared once, when the first sandbox of a
/// run is made, which is the one moment the answer is knowable: whatever held
/// them belonged to a process that has since gone. It also leaves a failed
/// test's store on disk to look at.
final class StoreSandbox {
    /// The parent every sandbox lives in, emptied on first use per run.
    private static let root: URL = {
        let parent = FileManager.default.temporaryDirectory
            .appending(path: "offlineclaim", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: parent)
        return parent
    }()

    let directory: URL

    init() throws {
        directory = Self.root.appending(
            path: UUID().uuidString,
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
    }

    /// Opens the stores, hands `body` a context, and lets the container go
    /// again before returning. Whatever `body` needs afterwards it has to
    /// return as a value: a `Hike` handed out here would outlive its store.
    @MainActor
    func withStore<Result>(_ body: (ModelContext) async throws -> Result) async throws -> Result {
        let context = ModelContext(
            try ModelContainer.openHikes(
                url: directory.appending(path: "OpenHikes.store"),
                localURL: directory.appending(path: "OpenHikesLocal.store")
            )
        )
        return try await body(context)
    }

    /// The synchronous half, inside an `autoreleasepool` so the container is
    /// really gone when this returns: SwiftData hands back autoreleased
    /// objects, and a pool that drains at some later point of the runtime's
    /// choosing is a store still holding its files open at the moment the
    /// directory is removed.
    @MainActor
    func withStore<Result>(_ body: (ModelContext) throws -> Result) throws -> Result {
        try autoreleasepool {
            let context = ModelContext(
                try ModelContainer.openHikes(
                    url: directory.appending(path: "OpenHikes.store"),
                    localURL: directory.appending(path: "OpenHikesLocal.store")
                )
            )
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
