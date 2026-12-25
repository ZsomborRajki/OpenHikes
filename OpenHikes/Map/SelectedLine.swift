//
//  SelectedLine.swift
//  OpenHikes
//
//  The selected hike's line, read once, off the main actor, for everything
//  that draws or measures it. Reading `route` decodes it whole, about 25 ms
//  for 20,000 points, so every reader is handed the same ``Read``.
//
//  A read is kept until its line is replaced: ``Hike/lineRevision`` moves, or
//  a ``refresh()`` finds another line in the store. Never watch `route` for
//  that. While a `@Query` of hikes is live, any save of any hike notifies it,
//  changed or not. A line another context saved moves no revision here, so
//  ``SelectedLineStoreWatch`` asks for the refresh.
//
//  A read that fails is not a missing row. Readers keep the line they hold,
//  and it stays owed: the first failure in a row asks for one refresh, and
//  after that the next ``read(of:)`` or the next save of the row does.
//  Nothing retries on a timer.
//
//  A reader with no screen makes one of these for a single read. If it would
//  take an empty line for an answer, it asks ``Read/failed`` first.

import Foundation
import Observation
import OpenHikesData
import os
import SwiftData
import Synchronization

@Observable
final class SelectedLine {
    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "SelectedLine")

    /// What a read takes from one save of the row. Both together, because a
    /// context of its own can see a later save than the main context holds, and
    /// another save's length would give the widget a wrong distance left.
    nonisolated struct Line: Sendable {
        let route: [RouteCoordinate]
        let distanceMeters: Double

        /// What a row that is gone reads as, and a fetch that failed.
        static let nothing = Self(route: [], distanceMeters: 0)
    }

    /// What a read found of the row. Only a failure leaves the line owed.
    nonisolated enum Found: Sendable {
        case line(Line)
        /// No row: a hike deleted here, or on another device.
        case gone
        case failed
    }

    /// One read of one hike's line, under way or landed. `Sendable`, so each
    /// reader's off-main work can wait for it there.
    nonisolated final class Read: Sendable {
        /// A line saved after this may not be in the read.
        let began: Date
        private let found: Task<Found, Never>
        private let replacement: Write

        init(began: Date, replacement: Write, found: Task<Found, Never>) {
            self.began = began
            self.replacement = replacement
            self.found = found
        }

        /// The line and its length, once read: nothing for a row that is gone, and
        /// `nil` for a fetch that failed.
        var line: Line? {
            get async {
                switch await found.value {
                case .line(let line): line
                case .gone: .nothing
                case .failed: nil
                }
            }
        }

        /// ``line``'s points. Empty for a row that is gone and for a fetch that
        /// failed.
        var route: [RouteCoordinate] {
            get async { await line?.route ?? [] }
        }

        /// The length stored beside ``route``, from the same save of the row.
        var distanceMeters: Double {
            get async { await line?.distanceMeters ?? 0 }
        }

        /// Whether the fetch failed, once the read has landed.
        var failed: Bool {
            get async { await line == nil }
        }

        /// Whether the hike's line has been replaced since this read named it.
        var isReplaced: Bool { replacement.isRaised }

        func markReplaced() { replacement.raise() }
    }

    /// Raised by the first change to a hike's line after a watch on it was armed,
    /// synchronously, because work begun on the old line can land before the hop
    /// that answers the change. One per watch: an observation can only be
    /// ignored, never cancelled.
    nonisolated final class Write: Sendable {
        private let raised = Mutex(false)

        var isRaised: Bool { raised.withLock { $0 } }

        func raise() { raised.withLock { $0 = true } }
    }

    /// Where a read takes the line from: ``HikePhotoSearchPlan/SourceRead``'s two
    /// cases, for the line and its length alone.
    nonisolated enum Source: Sendable {
        /// A saved row, fetched by its identifier into a context of the read's own.
        case saved(PersistentIdentifier, in: ModelContainer)
        /// The line itself, off a hike with edits its store has not had yet.
        case unsaved(Line)
        /// A hike deleted here.
        case gone

        /// From the store when every edit to `hike` is in it, and from `hike` when
        /// not. The hike's own flag rather than its context's, or a pending write to
        /// any other row would send every read back to the main actor.
        ///
        /// A screen can still hold a hike that has left its store, and reading its
        /// line off the detached row traps: see ``Hike/hasLeftItsStore``.
        @MainActor
        init(_ hike: Hike) {
            if hike.hasLeftItsStore {
                self = .gone
            } else if !hike.hasChanges, let container = hike.modelContext?.container {
                self = .saved(hike.persistentModelID, in: container)
            } else {
                self = .unsaved(Line(route: hike.route, distanceMeters: hike.distanceMeters))
            }
        }
    }

    /// The read handed out last, and the hike it is of, weakly, so a read does
    /// not keep a deleted hike around.
    @ObservationIgnored private var current: Read?
    @ObservationIgnored private weak var currentHike: Hike?
    /// Bumped by a ``refresh()`` that found a new line. Read only inside the
    /// watches ``watch(_:onChange:)`` arms.
    private var refreshes = 0
    /// The comparison a ``refresh()`` is making, if any.
    @ObservationIgnored private(set) var refreshing: Task<Void, Never>?
    @ObservationIgnored private var refreshesAgain = false
    /// Whether the last read of the line failed, so what its readers hold says
    /// nothing of the row. Observed, for ``ShownLine/isOwed``.
    private(set) var owesLine = false
    /// The look at whether the read started last failed. For the suites.
    @ObservationIgnored private(set) var landing: Task<Void, Never>?
    /// How a saved row is fetched, as a seam so a suite can see which thread it
    /// ran on.
    @ObservationIgnored private let fetch: @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?

    init(
        fetch: @escaping @Sendable (ModelContext, PersistentIdentifier) throws -> Hike? = SelectedLine.fetchHike
    ) {
        self.fetch = fetch
    }

    /// `hike`'s line as it stands: the read already made of it while nothing has
    /// replaced its line since, and a new read otherwise. One that failed is
    /// still handed out, because every reader holds it, and asks for a
    /// ``refresh()``.
    func read(of hike: Hike) -> Read {
        if let current, currentHike === hike, !current.isReplaced {
            if owesLine { refresh() }
            return current
        }
        // A reader still on the last hike would otherwise take a line that is
        // owed for the hike's: what is owed is known of one hike alone.
        if owesLine { current?.markReplaced() }
        let read = start(hike)
        current = read
        currentHike = hike
        owesLine = false
        landing = Task { [weak self] in
            guard await read.failed, let self, current === read else { return }
            oweLine()
        }
        return read
    }

    /// When the read handed out for `hike` began, or `nil` while none is. Starts
    /// none, unlike ``read(of:)``.
    func readBegan(for hike: Hike) -> Date? {
        guard let current, currentHike === hike else { return nil }
        return current.began
    }

    /// Watches `hike`'s line for a reader. The flag it returns is raised
    /// synchronously by the first change, and `onChange` is called once after it
    /// with that flag, which tells a reader its current watch from a replaced
    /// one. Armed before asking ``read(of:)``, once per reading.
    func watch(_ hike: Hike, onChange: @escaping @MainActor @Sendable (Write) -> Void) -> Write {
        let write = Write()
        withObservationTracking {
            trackLine(of: hike, hearingRefreshes: true)
        } onChange: {
            write.raise()
            Task { @MainActor in onChange(write) }
        }
        return write
    }

    /// Registers what a new line is, for the reads and the readers alike, so it
    /// is decided here and nowhere else. Not `route`: see the file header.
    ///
    /// A read's own watch does not hear refreshes: the refresh that installs a
    /// read is not a change to the line that read holds.
    private func trackLine(of hike: Hike, hearingRefreshes: Bool) {
        _ = hike.lineRevision
        if hearingRefreshes { _ = refreshes }
    }

    /// Reads the line of the hike last asked about from the store again, and if
    /// it is not the line the current read holds, makes it the current read and
    /// tells every watch.
    ///
    /// One comparison at a time: two at once compare against the same read, and
    /// the second to land would be dropped. A refresh asked for meanwhile runs
    /// after it.
    func refresh() {
        guard refreshing == nil else {
            refreshesAgain = true
            return
        }
        refreshing = Task { [weak self] in
            repeat {
                guard let self, let previous = current, let hike = currentHike else { break }
                refreshesAgain = false
                let fresh = start(hike)
                if await fresh.failed {
                    // The readers keep the line they hold.
                    if current === previous { oweLine() }
                    continue
                }
                let differs = await Self.differ(previous, fresh)
                guard current === previous else { continue }
                owesLine = false
                guard differs else { continue }
                current = fresh
                previous.markReplaced()
                refreshes &+= 1
            } while self?.refreshesAgain == true
            self?.refreshing = nil
        }
    }

    /// Owes the current read's line. Only the first failure in a row asks for a
    /// ``refresh()``.
    private func oweLine() {
        guard !owesLine else { return }
        owesLine = true
        refresh()
    }

    private func start(_ hike: Hike) -> Read {
        let replacement = Write()
        // Armed before the line is named, so a write that lands after it is a
        // new line rather than one this read already holds.
        withObservationTracking {
            trackLine(of: hike, hearingRefreshes: false)
        } onChange: {
            replacement.raise()
        }
        return Read(
            began: .now,
            replacement: replacement,
            found: Self.reading(Source(hike), fetch: fetch)
        )
    }

    /// Started outside any actor, so a reader waiting off the main actor never
    /// waits for the main actor.
    nonisolated private static func reading(
        _ source: Source,
        fetch: @escaping @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?
    ) -> Task<Found, Never> {
        Task { await readOffMain(source, fetch: fetch) }
    }

    /// Reads a saved row in a context made here and dropped on return, or hands
    /// an unsaved hike's line straight back.
    @concurrent
    nonisolated private static func readOffMain(
        _ source: Source,
        fetch: @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?
    ) async -> Found {
        assertOffMainThread("Reading the selected hike's line must stay off the main thread")
        switch source {
        case let .saved(id, container):
            do {
                guard let hike = try fetch(ModelContext(container), id) else { return .gone }
                return .line(Line(route: hike.route, distanceMeters: hike.distanceMeters))
            } catch {
                logger.error("Could not read the selected hike's line: \(error.localizedDescription, privacy: .public)")
                return .failed
            }
        case let .unsaved(line):
            return .line(line)
        case .gone:
            return .gone
        }
    }

    /// Whether two reads hold different lines, compared off the main actor: a
    /// long route is a long comparison. A read that failed holds none, which is
    /// not a line with no points.
    @concurrent
    nonisolated static func differ(_ old: Read, _ new: Read) async -> Bool {
        let before = await old.line
        let after = await new.line
        return before?.route != after?.route
    }

    /// The one row, by its persistent identifier, which names the row the
    /// caller's context holds: a column with no uniqueness constraint cannot.
    nonisolated static func fetchHike(_ context: ModelContext, _ id: PersistentIdentifier) throws -> Hike? {
        var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.persistentModelID == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}
