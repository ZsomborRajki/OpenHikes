//
//  LibraryLines.swift
//  OpenHikes
//
//  Every hike in the library, as the map draws it.
//
//  The map used to draw one of the hiker's own routes, the selected hike's.
//  Every other hike in the list was a row and nothing else, so a hiker looking
//  at a valley could not see which of its trails they had walked, saved or
//  drawn without opening them one at a time. This reads every finished hike's
//  line and hands the map a thinned copy of each, which it draws faded beneath
//  the selected route (`MapLibraryLines.swift`). A tap on one opens its hike.
//
//  ## What it costs, and where
//
//  A line is external storage, decoded whole when it is read: about 25 ms for
//  twenty thousand points (see `StoreHistoryCheck`). So no line is read on the
//  main actor, and none is read again without a reason:
//
//  - **Once each, off the main actor**, in a context of its own that is let go
//    before the next line is read, so a library of long recordings costs one
//    route's memory at a time. What survives the read is the outline, at most
//    ``LibraryLineOutline/maximumPoints`` points; the decoded route goes with
//    its context.
//  - **Newest first, a few at a time**, each batch published as it lands, so
//    the hikes at the top of the list are the first on the map.
//  - **Again only when the row may have been saved**: by the main context,
//    which `ModelContext.didSave` names (`RowsSavedHere`), or by an import,
//    such as an edit mirrored in from the hiker's other device, which the
//    store's history names. The wakes and the history are the ones the
//    Hilliest list keeps its figures true by (`StoreSaves`). Never by
//    observing `route`, which every save of any hike notifies while the hikes
//    list's `@Query` is up (#1228, #1253). Like the Hilliest list, it filters
//    on the row: a rename or a tint costs that one hike a read.
//
//  Who is in the library is asked off the main actor too, of the columns that
//  are not the line, each time the hikes' store is saved.
//
//  ## A read that fails
//
//  A save names its row once, and a fetch can fail. A hike whose read failed
//  would then keep its old line until it was next saved, however long that
//  took (#1281), so a read says which of three things it found
//  (``LibraryLines/LineRead``). A line is kept. A row that is gone asks for
//  nothing: the next listing takes its outline away, and only a listing ever
//  does. A fetch that failed says nothing about the row, so the outline stays
//  drawn and the line stays owed. Every pass asks for what is owed, whatever
//  woke it, so an unrelated save costs those hikes a read and no others.
//
//  Nor can what is owed be left to the next save, for the reason `StoreSaves`
//  gives of a look: the save it took may be the last. So a hike's first
//  failure asks for one more pass at once. A failure that holds asks for
//  nothing more, and that hike waits for whichever pass comes next.
//
//  A listing can fail as well, and what is drawn stays drawn. It takes the
//  wake of the save it was for and nothing else: no look has read history,
//  and nothing has taken the rows saved here, so the next pass to list still
//  finds that save (#1314). That pass must not wait for another save either,
//  so a listing's first failure asks for one more at once too, and one that
//  holds asks for nothing more.
//
//  Neither failure is tried again later, on a timer. A timer needs a clock,
//  and it wakes the task while nothing changes, which a recording in the
//  background rules out (*Energy policies in force* in AGENTS.md), for a
//  failure no store has been seen to make. The next save of the store, by
//  any context, ends the wait, and so does the next follow, which reads
//  every line.
//
//  ## What is not drawn
//
//  A recording's draft, which has no line until Stop writes one. And the
//  selected hike, which the map draws properly and leaves out of these: that
//  is the map's decision rather than this file's, so a selection costs no
//  read here.
//
//  ## The rows draw them too
//
//  A hike's row in the list leads with its line (``HikeRowMark``), fitted in
//  the read that thins the map's (``HikeLineSketch``): no second read, and no
//  route decoded for a list. It is fitted from the route, never from the
//  map's outline, which joins the line across the pauses past its budget,
//  where a row would draw the join as trail.
//
//  A row does not read ``lines``, which changes with every batch that lands
//  and would redraw every row on screen for each. Each row asks for its own
//  hike's line (``rowLine(of:)``), an object of its own, so a line landing
//  redraws that hike's row and no other.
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
    /// The hike's own colour, `#RRGGBB` or `#RRGGBBAA`, read with its row.
    let tintHex: String
    /// The line thinned and cut at its pauses: see ``LibraryLineOutline``.
    let runs: [[CLLocationCoordinate2D]]
    /// Which read of the line this is. Two lines of one hike and one revision
    /// are the same points, so equality never compares them.
    let revision: Int

    var id: UUID { hikeID }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hikeID == rhs.hikeID && lhs.tintHex == rhs.tintHex && lhs.revision == rhs.revision
    }
}

/// One hike's line as its row draws it: an object a hike, so that a row
/// reading its own is redrawn by its own line alone. See *The rows draw them
/// too* in the file header.
@MainActor
@Observable
final class HikeRowLine {
    /// The line, or `nil` while it has not been read, and for a hike that
    /// has none. Written by ``LibraryLines`` and nothing else.
    var sketch: HikeLineSketch?

    init(sketch: HikeLineSketch?) {
        self.sketch = sketch
    }
}

/// The library's lines, kept true for the map — see the file header.
@MainActor
@Observable
final class LibraryLines {
    /// A hike as the library is listed: everything about it but its line.
    nonisolated struct ListedHike: Sendable {
        let id: UUID
        let row: PersistentIdentifier
        let tintHex: String
        let isRecording: Bool
    }

    /// How the library is listed: ``listHikes(in:)``, or a stand-in. A
    /// listing that throws keeps what is drawn rather than clearing it: see
    /// the file header.
    typealias Listing = @concurrent @Sendable (ModelContainer) async throws -> [ListedHike]
    /// How lines are read and thinned: ``readLines(_:in:)``, or a stand-in a
    /// suite counts.
    typealias Reading = @concurrent @Sendable ([UUID], ModelContainer) async -> [UUID: LineRead]

    /// What a read found of one hike's line. A fetch that failed and a row
    /// that is gone are told apart, because only the first still owes a line:
    /// see the file header.
    nonisolated enum LineRead: Sendable {
        /// The line, thinned and cut at its pauses for the map (see
        /// ``LibraryLineOutline``), and as its row draws it, or `nil` for a
        /// line with nothing in it to draw.
        case line([[CLLocationCoordinate2D]], sketch: HikeLineSketch?)
        /// No row: the hike has gone since it was listed.
        case gone
        /// The fetch failed, which says nothing about the row.
        case failed
    }

    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "LibraryLines")

    /// How many lines are read between publications: few enough that the
    /// first hikes reach the map in a moment, enough that a long library does
    /// not redraw the map once per hike.
    static let batchSize = 8

    /// Every finished hike's line, newest first.
    private(set) var lines: [LibraryLine] = []

    /// How many passes a failed read or listing has asked for. A seam: the
    /// pass one asks for looks like any other, so without this a failure that
    /// kept asking would look like a busy store.
    @ObservationIgnored private(set) var retries = 0

    /// What a tap on a line opens: the same way in a widget's tap takes, see
    /// ``HikeOpenRequests``.
    @ObservationIgnored private let openRequests: HikeOpenRequests
    /// Each hike's outline as last read, by hike.
    @ObservationIgnored private var outlines: [UUID: Outline] = [:]
    @ObservationIgnored private var reads = 0
    /// The line of each hike whose row has asked for it: see ``rowLine(of:)``.
    @ObservationIgnored private var rowLines: [UUID: HikeRowLine] = [:]

    private struct Outline {
        let runs: [[CLLocationCoordinate2D]]
        /// The line as its row draws it: see *The rows draw them too*.
        let sketch: HikeLineSketch?
        let revision: Int
    }

    init(openRequests: HikeOpenRequests) {
        self.openRequests = openRequests
    }

    /// Opens the hike whose line was tapped, as its widget would: selected,
    /// drawn properly and pushed, or left alone when its screen is already up.
    func open(hikeID: UUID) {
        openRequests.open(hikeID: hikeID)
    }

    /// The line of `hikeID` as its row draws it, kept true as ``lines`` is:
    /// empty until the hike's line has been read, and for a recording's
    /// draft, which has none.
    ///
    /// The same object each time it is asked for, so a row that reads its
    /// sketch is redrawn when its own hike's line lands or changes and by
    /// nothing else here. See the file header.
    func rowLine(of hikeID: UUID) -> HikeRowLine {
        if let kept = rowLines[hikeID] { return kept }
        let made = HikeRowLine(sketch: outlines[hikeID]?.sketch)
        rowLines[hikeID] = made
        return made
    }

    /// Keeps ``lines`` true for as long as the calling task runs: every line
    /// first, newest first, then each hike whose row may have been saved or
    /// whose last read failed. See the file header.
    ///
    /// Every line first even when an earlier task left some read: what a save
    /// between that task's end and this one's start wrote, nothing here was
    /// watching for. Those lines stay drawn until their new reads land.
    ///
    /// - Parameters:
    ///   - listing: How the library is listed. A seam.
    ///   - reading: How lines are read and thinned. A seam.
    ///   - checking: How the store's history is read. A seam.
    func follow(
        in container: ModelContainer,
        listing: Listing = LibraryLines.listHikes,
        reading: Reading = LibraryLines.readLines,
        checking: @escaping StoreHistoryCheck.Making = StoreHistoryCheck.answer
    ) async {
        let saves = StoreSaves(in: container, checking: checking)
        let savedHere = RowsSavedHere(by: container.mainContext, of: [Hike.self], waking: saves)
        var isFirstPass = true
        // The hikes whose last read failed, and whether the last listing
        // did: see the file header.
        var owed: Set<UUID> = []
        var listingFailed = false
        for await _ in saves.changes {
            let listed: [ListedHike]
            do {
                listed = try await listing(container)
            } catch {
                // What is drawn stays drawn, and what was saved stays to be
                // found. A first failure asks for one more pass, as a read's
                // does, and one that holds for none.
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
            // Emptied, never let go: a row keeps the object it was handed, so
            // a hike saved after this listing was made, whose row has already
            // asked, must find the same one when its line lands.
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
            // Before any read, so a deleted hike or a new colour is on the map
            // at once rather than after the lines that are due.
            publish(listed)
            var failed: Set<UUID> = []
            for batch in due.chunks(ofCount: Self.batchSize) {
                let read = await reading(Array(batch), container)
                guard !Task.isCancelled else { return }
                failed.formUnion(keep(read, of: batch))
                publish(listed)
            }
            // A hike's first failure asks for one more pass, and one that
            // holds for none, so a failure that lasts cannot spin.
            if !failed.isSubset(of: owed) { askForOneMorePass(of: saves) }
            owed = failed
        }
    }

    /// Wakes the task once more, as a save would, and counts it.
    private func askForOneMorePass(of saves: StoreSaves) {
        retries += 1
        saves.wake()
    }

    /// Keeps the lines `read` found of `hikeIDs`, and answers the hikes whose
    /// reads failed, which keep the outlines they have. A hike it says nothing
    /// of is one of those: nothing says its line was read.
    private func keep(_ read: [UUID: LineRead], of hikeIDs: some Sequence<UUID>) -> Set<UUID> {
        var failed: Set<UUID> = []
        for hikeID in hikeIDs {
            switch read[hikeID] {
            case let .line(runs, sketch):
                reads += 1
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

    /// The listed hikes that have a line, in the order they were listed.
    private func publish(_ listed: [ListedHike]) {
        lines = listed.compactMap { hike in
            guard !hike.isRecording, let outline = outlines[hike.id], !outline.runs.isEmpty else { return nil }
            return LibraryLine(hikeID: hike.id, tintHex: hike.tintHex, runs: outline.runs, revision: outline.revision)
        }
    }
}

// MARK: - Reading the store

nonisolated extension LibraryLines {
    /// Every hike in the library, newest first, without its line: the order
    /// the hikes list draws by default, so the lines read first are the rows
    /// at its top.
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

    /// What was found of each of `hikeIDs`' lines, each thinned for the map
    /// and fitted for its row.
    /// A cancelled read leaves the rest out.
    ///
    /// A context per line, let go before the next is read, so the decoded
    /// routes do not pile up in one: see the file header.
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

    /// What `fetching` a hike's row finds of its line. Apart from the read so
    /// that a suite can fail a fetch, which a real store does not do on demand.
    static func lineRead(fetching: () throws -> Hike?) -> LineRead {
        do {
            guard let hike = try fetching() else { return .gone }
            let route = hike.route
            let sketch = HikeLineSketch(route: route)
            return .line(LibraryLineOutline.runs(of: route), sketch: sketch.runs.isEmpty ? nil : sketch)
        } catch {
            logger.error("Could not read a library line: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }
}
