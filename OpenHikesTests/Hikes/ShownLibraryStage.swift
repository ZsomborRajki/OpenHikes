//
//  ShownLibraryStage.swift
//  OpenHikesTests
//
//  What `ShownTotalsTests` and `ShownHistoryTests` stand on: a library on a
//  store of its own with a value followed over it, and the reads and the
//  listings a test fails, holds or counts.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

/// A library on a store of its own, followed while a test runs.
@MainActor
final class ShownLibraryStage<Value: Equatable & Sendable> {
    let container: ModelContainer
    let shown = ShownLibrary<Value>()
    private let reading: ShownLibrary<Value>.Reading
    private let listing: ShownLibrary<Value>.Listing
    private var task: Task<Void, Never>?

    var main: ModelContext { container.mainContext }

    init(
        reading: @escaping ShownLibrary<Value>.Reading,
        listing: @escaping ShownLibrary<Value>.Listing = LibraryTotalsSweep.listRows,
        onDisk: Bool = false
    ) throws {
        if onDisk {
            let directory = shownLibrarySandbox.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            container = try ModelContainer.openHikes(
                url: directory.appending(path: "OpenHikes.store"),
                localURL: directory.appending(path: "OpenHikesLocal.store")
            )
        } else {
            container = try Fixture.modelContainer()
        }
        container.mainContext.autosaveEnabled = false
        self.reading = reading
        self.listing = listing
    }

    func start() {
        task = follow(reading: reading, listing: listing)
    }

    /// One more follow of the same value, as a rotation makes one beside the
    /// list it is replacing. The caller cancels it.
    func follow(
        reading: @escaping ShownLibrary<Value>.Reading,
        listing: @escaping ShownLibrary<Value>.Listing = LibraryTotalsSweep.listRows
    ) -> Task<Void, Never> {
        Task { [shown, container] in
            await shown.follow(in: container, calendar: .current, reading: reading, listing: listing)
        }
    }

    func stop() {
        task?.cancel()
    }

    /// Waits for the follow to end, once it has been stopped.
    func finished() async {
        await task?.value
    }

    /// Waits until a pass that began after every wake so far has finished:
    /// everything saved by now has been looked at, and read if it was due.
    func settle() async {
        let woken = shown.wakes
        await settleDelegateHop(until: "a pass has answered every wake so far") { [shown] in
            shown.answeredWakes >= woken
        }
    }
}

/// Where on-disk stores go: emptied once per run, never during one, for the
/// reason `HikeListElevationStage` gives.
private let shownLibrarySandbox: URL = {
    let root = FileManager.default.temporaryDirectory
        .appending(path: "shown-library", directoryHint: .isDirectory)
    try? FileManager.default.removeItem(at: root)
    return root
}()

nonisolated private struct ReadFailure: Error {}

/// A read that fails every time it is asked until the test lets it recover,
/// and then reads the library as `reading` does. Never a number of failures:
/// a follow can be woken by another store's save before it has named its own,
/// and a read that landed then would take the failure down before a test saw it.
nonisolated final class FailingLibraryReads<Value: Equatable & Sendable>: Sendable {
    private let reading: ShownLibrary<Value>.Reading
    private let fails = Mutex(true)

    init(_ reading: @escaping ShownLibrary<Value>.Reading) {
        self.reading = reading
    }

    @concurrent
    func read(
        _ container: ModelContainer,
        asOf date: Date,
        calendar: Calendar
    ) async throws -> ShownLibrary<Value>.Read {
        if fails.withLock({ $0 }) { throw ReadFailure() }
        return try await reading(container, date, calendar)
    }

    /// Lets every read begun from here on land.
    func recover() {
        fails.withLock { $0 = false }
    }
}

/// A read that takes the library as it stands and then waits to be let go
/// before it answers, or fails: a long library, read across a save.
nonisolated final class HeldLibraryReads<Value: Equatable & Sendable>: Sendable {
    private struct Gate {
        var isLetGo = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let reading: ShownLibrary<Value>.Reading
    private let gate = Mutex(Gate())
    private let fails: Bool

    /// How many reads have taken the library and are waiting.
    var holding: Int { gate.withLock { $0.waiting.count } }

    /// - Parameter failing: Whether a read fails once it is let go.
    init(_ reading: @escaping ShownLibrary<Value>.Reading, failing: Bool = false) {
        self.reading = reading
        fails = failing
    }

    @concurrent
    func read(
        _ container: ModelContainer,
        asOf date: Date,
        calendar: Calendar
    ) async throws -> ShownLibrary<Value>.Read {
        let read = try await reading(container, date, calendar)
        await withCheckedContinuation { continuation in
            let isLetGo = gate.withLock { gate in
                if !gate.isLetGo { gate.waiting.append(continuation) }
                return gate.isLetGo
            }
            if isLetGo { continuation.resume() }
        }
        if fails { throw ReadFailure() }
        return read
    }

    /// Lets the reads waiting now answer. One begun later is held in turn.
    func open() {
        let waiting = gate.withLock { gate in
            defer { gate.waiting = [] }
            return gate.waiting
        }
        waiting.forEach { $0.resume() }
    }

    /// Lets every read answer, now and from here on, so no task is left
    /// waiting when a test ends.
    func letGo() {
        gate.withLock { $0.isLetGo = true }
        open()
    }
}

/// The library's listing, counted: a follow lists once a pass, and only
/// once the pass before it is over.
nonisolated final class CountedLibraryListings: Sendable {
    private let count = Mutex(0)

    var calls: Int { count.withLock { $0 } }

    @concurrent
    func list(_ container: ModelContainer) async throws -> Set<PersistentIdentifier> {
        count.withLock { $0 += 1 }
        return try await LibraryTotalsSweep.listRows(in: container)
    }
}
