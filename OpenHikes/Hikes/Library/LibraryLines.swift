//
//  LibraryLines.swift
//  OpenHikes
//
//  Every finished hike's line, thinned, as the map draws it faded beneath the
//  selected route (`MapLibraryLines.swift`) and as its row draws it, and what
//  it climbs, which the list can be sorted by (`HikeListMetrics.swift`).
//
//  A line is external storage, decoded whole when it is read, so:
//
//  - It is read off the main actor, in a context of its own that is let go
//    before the next line is read: one route's memory at a time.
//  - The newest are read first, a few at a time, so the hikes at the top of the
//    list are the first on the map.
//  - It is read again only when its row may have been saved, which
//    `StoreSaves.swift` and `RowsSavedHere` answer. Never by observing `route`,
//    which every save of any hike notifies while the hikes list's `@Query` is
//    up.
//
//  A recording's draft has no line until Stop writes one. The selected hike's
//  is here too, and the map leaves it out, so a selection costs no read.
//

import Algorithms
import CoreLocation
import Foundation
import Observation
import OpenHikesData
import os
import SwiftData

/// One hike's line, as the map draws it when the hike is not selected.
nonisolated struct LibraryLine: Identifiable, Equatable, Sendable {
    let hikeID: UUID
    /// The hike's own color, `#RRGGBB` or `#RRGGBBAA`.
    let tintHex: String
    /// Cut at its pauses: see ``LibraryLineOutline``.
    let runs: [[CLLocationCoordinate2D]]
    /// Which read of the line this is. One hike and one revision are the same
    /// points, so equality never compares them.
    let revision: Int

    var id: UUID { hikeID }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hikeID == rhs.hikeID && lhs.tintHex == rhs.tintHex && lhs.revision == rhs.revision
    }
}

/// One hike's line as its row draws it. See *The rows draw them too* on
/// ``LibraryLines``.
@MainActor
@Observable
final class HikeRowLine {
    /// `nil` while the line has not been read, and for a hike that has none.
    /// Written by ``LibraryLines`` and nothing else.
    var sketch: HikeLineSketch?

    init(sketch: HikeLineSketch?) {
        self.sketch = sketch
    }
}

/// The library's lines, kept true for the map.
///
/// ## A read that fails
///
/// A fetch that failed says nothing about the row, so its outline stays drawn
/// and its line stays owed, and every pass asks again for what is owed. A first
/// failure, of a read, of a listing or of storing the climbs, asks for one more
/// pass at once, because the save it took may be the last, and one that holds
/// asks for nothing more (`StoreSaves.swift`). No timer tries again: it would
/// wake the task while nothing changes, which a recording in the background
/// rules out (*Energy policies in force* in AGENTS.md).
///
/// ## The rows draw them too
///
/// A hike's row leads with its line (``HikeRowMark``), fitted in the same read
/// as the map's. A row does not read ``lines``, which changes with every batch
/// that lands and would redraw every row for each. It asks for its own hike's
/// (``rowLine(of:)``), an object of its own, so a line landing redraws that row
/// and no other.
@MainActor
@Observable
final class LibraryLines {
    /// A hike as it is listed: everything about it but its line.
    nonisolated struct ListedHike: Sendable {
        let id: UUID
        let row: PersistentIdentifier
        let tintHex: String
        let isRecording: Bool
    }

    /// How the library is listed. A listing that throws keeps what is drawn.
    typealias Listing = @concurrent @Sendable (ModelContainer) async throws -> [ListedHike]
    /// How lines are read and thinned.
    typealias Reading = @concurrent @Sendable ([UUID], ModelContainer) async -> [UUID: LineRead]

    /// What a read found of one hike's line. Only a failed fetch still owes
    /// one.
    nonisolated enum LineRead: Sendable {
        /// The line cut for the map (``LibraryLineOutline``), and as its row
        /// draws it, or `nil` where there is nothing to draw.
        case line([[CLLocationCoordinate2D]], sketch: HikeLineSketch?, relief: HikeListMetrics.Relief)
        /// The hike has gone since it was listed. The next listing takes it off
        /// the map.
        case gone
        case failed
    }

    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "LibraryLines")

    /// How many lines are read at a time. The newest reach the map as soon
    /// as the first batch is ready.
    static let batchSize = 8

    /// Every finished hike's line, newest first.
    private(set) var lines: [LibraryLine] = []

    /// Moves once for a pass that wrote a hike's climb, however many it wrote,
    /// so that a list in that order arranges itself again once.
    private(set) var reliefRevision = 0

    /// How many passes a failure has asked for. A seam: such a pass looks like
    /// any other, so a failure that kept asking would look like a busy store.
    @ObservationIgnored private(set) var retries = 0

    /// What a tap on a line opens.
    @ObservationIgnored private let openRequests: HikeOpenRequests
    @ObservationIgnored private var outlines: [UUID: Outline] = [:]
    @ObservationIgnored private var reads = 0
    /// What the lines read since the last write climb. Kept when the store
    /// refuses it, for the next pass to write.
    @ObservationIgnored private var unwrittenRelief: [UUID: HikeListMetrics.Relief] = [:]
    /// The line of each hike whose row has asked for it.
    @ObservationIgnored private var rowLines: [UUID: HikeRowLine] = [:]

    private struct Outline {
        let runs: [[CLLocationCoordinate2D]]
        let sketch: HikeLineSketch?
        let revision: Int
    }

    init(openRequests: HikeOpenRequests) {
        self.openRequests = openRequests
    }

    /// Opens the hike whose line was tapped, as its widget would.
    func open(hikeID: UUID) {
        openRequests.open(hikeID: hikeID)
    }

    /// The line of `hikeID` as its row draws it: the same object each time it
    /// is asked for, and empty until the line has been read.
    func rowLine(of hikeID: UUID) -> HikeRowLine {
        if let kept = rowLines[hikeID] { return kept }
        let made = HikeRowLine(sketch: outlines[hikeID]?.sketch)
        rowLines[hikeID] = made
        return made
    }

    /// Keeps ``lines`` true for as long as the calling task runs.
    ///
    /// Every line is read first, even when an earlier task left some read:
    /// nothing here was watching for what was saved between the two. Those
    /// lines stay drawn until their new reads land.
    func follow(
        in container: ModelContainer,
        listing: Listing = LibraryLines.listHikes,
        reading: Reading = LibraryLines.readLines,
        checking: @escaping StoreHistoryCheck.Making = StoreHistoryCheck.answer,
        now: () -> ContinuousClock.Instant = { .now },
        saving: (ModelContext) throws -> Void = { try $0.save() }
    ) async {
        let saves = StoreSaves(in: container, checking: checking)
        let savedHere = RowsSavedHere(by: container.mainContext, of: [Hike.self], waking: saves)
        var isFirstPass = true
        var owed: Set<UUID> = []
        var listingFailed = false
        var reliefFailed = false
        for await _ in saves.changes {
            let listed: [ListedHike]
            do {
                listed = try await listing(container)
            } catch {
                // What was saved stays to be found, because no look has read
                // history yet and nothing has taken the rows saved here.
                Self.logger.error("Could not list the library: \(error.localizedDescription, privacy: .public)")
                guard !Task.isCancelled else { return }
                if !listingFailed { askForOneMorePass(of: saves) }
                listingFailed = true
                continue
            }
            listingFailed = false
            guard !Task.isCancelled else { return }
            saves.watch(store: listed.firstNonNil(\.row.storeIdentifier))
            var saved = savedHere.take()
            saved.formUnion(await saves.savedRows(among: Set(listed.map(\.row))))
            guard !Task.isCancelled else { return }
            let listedIDs = Set(listed.map(\.id))
            outlines = outlines.filter { listedIDs.contains($0.key) }
            // Emptied, never let go: a hike saved after this listing was made,
            // whose row has already asked, must find the same object when its
            // line lands.
            for (hikeID, rowLine) in rowLines where !listedIDs.contains(hikeID) {
                rowLine.sketch = nil
            }
            let isStale = isFirstPass
            isFirstPass = false
            let due = listed
                .filter { hike in
                    !hike.isRecording
                        && (isStale || outlines[hike.id] == nil || saved.contains(hike.row) || owed.contains(hike.id))
                }
                .map(\.id)
            // Before any read, so a deleted hike or a new color shows at once.
            publish(listed)
            var failed: Set<UUID> = []
            var updates = MapUpdates()
            for batch in due.chunks(ofCount: Self.batchSize) {
                let read = await reading(Array(batch), container)
                guard !Task.isCancelled else { return }
                failed.formUnion(keep(read, of: batch))
                if updates.shouldPublish(last: batch.endIndex == due.endIndex, at: now()) { publish(listed) }
            }
            if !failed.isSubset(of: owed) { askForOneMorePass(of: saves) }
            owed = failed
            let isReliefStored = await writeRelief(in: container, saving: saving)
            if !isReliefStored, !reliefFailed { askForOneMorePass(of: saves) }
            reliefFailed = !isReliefStored
        }
    }

    /// Answers whether everything is stored.
    private func writeRelief(in container: ModelContainer, saving: (ModelContext) throws -> Void) async -> Bool {
        guard !unwrittenRelief.isEmpty else { return true }
        do {
            let changed = try await HikeListMetrics.changed(among: unwrittenRelief, in: container)
            guard !Task.isCancelled else { return true }
            if try HikeListMetrics.cacheElevation(changed, in: container, save: saving) { reliefRevision += 1 }
            unwrittenRelief = [:]
            return true
        } catch {
            Self.logger.error("Could not keep the library's climbs: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func askForOneMorePass(of saves: StoreSaves) {
        retries += 1
        saves.wake()
    }

    /// Keeps the lines `read` found, and answers the hikes whose reads failed.
    /// A hike it says nothing of is one of those.
    private func keep(_ read: [UUID: LineRead], of hikeIDs: some Sequence<UUID>) -> Set<UUID> {
        var failed: Set<UUID> = []
        for hikeID in hikeIDs {
            switch read[hikeID] {
            case let .line(runs, sketch, relief):
                reads += 1
                unwrittenRelief[hikeID] = relief
                outlines[hikeID] = Outline(runs: runs, sketch: sketch, revision: reads)
                rowLines[hikeID]?.sketch = sketch
            case .gone:
                break // The next listing takes it off the map.
            case .failed, nil:
                failed.insert(hikeID)
            }
        }
        return failed
    }

    private func publish(_ listed: [ListedHike]) {
        lines = listed.compactMap { hike in
            guard !hike.isRecording, let outline = outlines[hike.id], !outline.runs.isEmpty else { return nil }
            return LibraryLine(hikeID: hike.id, tintHex: hike.tintHex, runs: outline.runs, revision: outline.revision)
        }
    }

    /// Each publication rebuilds the whole overlay's list of strokes. Combine
    /// fast reads, up to 32 new lines at once, without starting a timer or
    /// holding up the first batch, the last one or a slow read. Rows get
    /// their sketches in `keep` as soon as the read finishes.
    private struct MapUpdates {
        private static let maximumBatches = 4
        private static let interval = Duration.milliseconds(50)

        private var next: ContinuousClock.Instant?
        private var waiting = 0

        mutating func shouldPublish(last: Bool, at now: ContinuousClock.Instant) -> Bool {
            waiting += 1
            if !last, let next, now < next, waiting < Self.maximumBatches { return false }
            next = now + Self.interval
            waiting = 0
            return true
        }
    }
}

// MARK: - Reading the store

nonisolated extension LibraryLines {
    /// Newest first, as the hikes list draws by default, and without a line.
    @concurrent
    static func listHikes(in container: ModelContainer) async throws -> [ListedHike] {
        assertOffMainThread("Listing the library's lines must stay off the main thread")
        var descriptor = FetchDescriptor<Hike>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.propertiesToFetch = [\.id, \.tintHex, \.isRecording]
        return try ModelContext(container).fetch(descriptor).map { hike in
            ListedHike(
                id: hike.id,
                row: hike.persistentModelID,
                tintHex: hike.tintHex,
                isRecording: hike.isRecording
            )
        }
    }

    /// Reads each of `hikeIDs`' lines, in a context let go before the next, so
    /// the decoded routes do not pile up in one. A cancelled read leaves the
    /// rest out.
    @concurrent
    static func readLines(_ hikeIDs: [UUID], in container: ModelContainer) async -> [UUID: LineRead] {
        assertOffMainThread("Reading the library's lines must stay off the main thread")
        var read: [UUID: LineRead] = [:]
        for hikeID in hikeIDs {
            guard !Task.isCancelled else { break }
            autoreleasepool {
                var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == hikeID })
                descriptor.fetchLimit = 1
                let context = ModelContext(container)
                read[hikeID] = lineRead { try context.fetch(descriptor).first }
            }
        }
        return read
    }

    /// Apart from the read so that a suite can fail a fetch, which a real store
    /// does not do on demand.
    static func lineRead(fetching: () throws -> Hike?) -> LineRead {
        do {
            guard let hike = try fetching() else { return .gone }
            let route = hike.route
            let sketch = HikeLineSketch(route: route)
            return .line(
                LibraryLineOutline.runs(of: route),
                sketch: sketch.runs.isEmpty ? nil : sketch,
                relief: HikeListMetrics.Relief(of: route)
            )
        } catch {
            logger.error("Could not read a library line: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }
}
