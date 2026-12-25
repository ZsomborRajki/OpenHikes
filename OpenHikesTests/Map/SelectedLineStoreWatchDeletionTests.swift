//
//  SelectedLineStoreWatchDeletionTests.swift
//  OpenHikesTests
//
//  The followed hike deleted by another context, which here is what
//  `SelectedLineStoreWatchTests` has stand in for iCloud's import.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

@Suite("Selected line store watch: a deleted hike")
struct SelectedLineStoreWatchDeletionTests {
    private struct Stage {
        let container: ModelContainer
        let hike: Hike
        let hikeID: UUID
        let neighbor: Hike
        let rows: RowLooks
        let heard: Heard
        let watch: SelectedLineStoreWatch

        /// Saves, and waits until the watch has looked at the store for it.
        func checked(after save: () async throws -> Void) async throws {
            let checks = watch.completedChecks
            try await save()
            await settleDelegateHop(until: "the watch has checked the store") {
                watch.completedChecks > checks && watch.isSettled
            }
        }

        func deleteElsewhere() async throws {
            try await SelectedLineStoreWatchTests.saveElsewhere(hikeID, in: container) { stored in
                stored.modelContext?.delete(stored)
            }
        }

        func follow() async {
            watch.follow(hike, since: .now)
            await settleDelegateHop(until: "the watch has caught up with the hike") { watch.isSettled }
        }
    }

    private func stage() async throws -> Stage {
        let container = try Scratch.container()
        let main = container.mainContext
        let hike = Fixture.hike(in: main, title: "Followed")
        let neighbor = Fixture.hike(in: main, title: "Neighbor")
        try await RemoteChangeLog.save(main, settling: hike)
        let rows = RowLooks()
        let heard = Heard()
        let watch = SelectedLineStoreWatch(
            fetching: rows.fetch,
            hikeIsGone: { heard.gone.append($0) },
            lineMayHaveChanged: { heard.lineChanges += 1 }
        )
        return Stage(
            container: container,
            hike: hike,
            hikeID: hike.id,
            neighbor: neighbor,
            rows: rows,
            heard: heard,
            watch: watch
        )
    }

    @Test("a hike deleted elsewhere is reported once, reads as deleted, and is followed no more")
    func aDeletionElsewhereIsReportedOnce() async throws {
        let stage = try await stage()
        await stage.follow()
        #expect(stage.heard.gone.isEmpty, "precondition: the store holds it")

        try await stage.deleteElsewhere()
        #expect(stage.hike.modelContext != nil, "the main context is not told")
        await settleDelegateHop(until: "the deletion is reported") { !stage.heard.gone.isEmpty }

        #expect(!stage.hike.isAttached)
        #expect(stage.hike.hasLeftItsStore)
        let checks = stage.watch.completedChecks
        stage.watch.follow(stage.hike, since: .now)
        #expect(stage.watch.isSettled && stage.watch.completedChecks == checks, "there is no row to follow")
        #expect(stage.heard.gone == [stage.hikeID])
        #expect(stage.heard.lineChanges == 0)
        #expect(stage.rows.ranOnMainThread == [false, false], "as it was taken up, and for the deletion")
    }

    /// A recording saves its hike's store every few seconds.
    @Test("the store is asked for the row as the hike is taken up, and by no save that deletes nothing of it")
    func anOrdinarySaveAsksForNoRow() async throws {
        let stage = try await stage()
        await stage.follow()
        #expect(stage.rows.ranOnMainThread.count == 1)

        try await stage.checked {
            try await SelectedLineStoreWatchTests.saveElsewhere(stage.hikeID, in: stage.container) { stored in
                stored.title = "Renamed"
            }
        }
        #expect(stage.heard.lineChanges == 1, "precondition: the hike's own save is looked at")
        try await stage.checked {
            try await SelectedLineStoreWatchTests.saveElsewhere(stage.neighbor.id, in: stage.container) { stored in
                stored.modelContext?.delete(stored)
            }
        }
        try await stage.checked {
            stage.hike.tintHex = "#FF0000"
            try stage.container.mainContext.save()
        }

        #expect(stage.rows.ranOnMainThread.count == 1)
        #expect(stage.heard.gone.isEmpty)
        #expect(stage.hike.isAttached)
    }

    @Test("a look that fails changes nothing, and is asked again at the next save")
    func aFailedLookIsAskedAgain() async throws {
        let stage = try await stage()
        await stage.follow()
        stage.rows.fail(true)

        try await stage.checked { try await stage.deleteElsewhere() }
        #expect(stage.rows.ranOnMainThread.count == 2, "precondition: the store was asked")
        #expect(stage.heard.gone.isEmpty)
        #expect(stage.hike.isAttached, "a read that failed says nothing of the row")

        stage.rows.fail(false)
        try await stage.checked {
            try await SelectedLineStoreWatchTests.saveElsewhere(stage.neighbor.id, in: stage.container) { stored in
                stored.title = "Renamed"
            }
        }

        #expect(stage.heard.gone == [stage.hikeID])
    }

    /// The recorder goes on with a draft whose row is gone, and has rules of its
    /// own for it.
    @Test("a recording's draft deleted elsewhere is left to the recorder")
    func aRecordingsDraftIsLeftAlone() async throws {
        let stage = try await stage()
        stage.hike.isRecording = true
        try await RemoteChangeLog.save(stage.container.mainContext, settling: stage.hike)
        await stage.follow()

        try await stage.checked { try await stage.deleteElsewhere() }

        #expect(stage.heard.gone.isEmpty)
        #expect(stage.hike.isAttached)
    }

    /// No history that a check reads reaches back to such a deletion.
    @Test("a hike deleted before it was followed is found out as it is taken up")
    func aHikeDeletedBeforeItIsFollowedIsFoundOut() async throws {
        let stage = try await stage()
        try await stage.deleteElsewhere()

        await stage.follow()

        #expect(stage.heard.gone == [stage.hikeID])
        #expect(!stage.hike.isAttached)
    }
}

private final class Heard {
    var gone: [UUID] = []
    var lineChanges = 0
}

/// The watch's questions for the row, and whether each ran on the main thread.
nonisolated private final class RowLooks: Sendable {
    private let state = Mutex((threads: [Bool](), fails: false))

    var ranOnMainThread: [Bool] { state.withLock { $0.threads } }

    func fail(_ fails: Bool) { state.withLock { $0.fails = fails } }

    func fetch(_ context: ModelContext, _ id: PersistentIdentifier) throws -> Hike? {
        let fails = state.withLock { state in
            state.threads.append(Thread.isMainThread)
            return state.fails
        }
        if fails { throw CocoaError(.fileReadUnknown) }
        return try SelectedLine.fetchHike(context, id)
    }
}
