//
//  PhotoDiscoveryController.swift
//  OpenHikes
//
//  The state behind "Find Photos of This Hike": ask, search, offer, import.
//
//  Held by a ``PhotoDiscoverySession``, so a rotation keeps the search and the
//  choice. Each presentation starts from nothing: the button calls ``reset()``
//  before the sheet is up, and closing the sheet cancels a running import.
//
//  - Permission is asked for after the plan is built, so nobody is prompted for
//    a hike that has nothing to match against.
//  - Nothing is imported that was not shown and ticked first.
//  - An import that fails partway keeps the photos it stored.
//  - Under limited access every answer is about the chosen subset, so
//    ``libraryAccess`` is kept for the sheet to say so.
//
//  A plan describes the line it was read from, and that line can be edited, or
//  synced from another device, during any wait. So the plan's fingerprint is
//  compared with the store before a search writes its answer, at each save
//  while the sheet is up (``followSaves(of:)``), and before each photo is
//  attached. A plan that no longer matches is built again, and what the hiker
//  unticked stays unticked. Only the newest search may write its answer.
//
//  A failed read ends in ``Phase/readFailed`` and never counts as a hike that
//  has gone. ``PhotoDiscoveryWork`` has where the work runs.
//

import Algorithms
import Foundation
import Observation
import OpenHikesData
import os
import SwiftData
import SwiftUI

@Observable
@MainActor
final class PhotoDiscoveryController {
    /// Longest edge of a review-grid thumbnail, in pixels: over the cell at 3×.
    static let thumbnailPixelSize = 400

    /// Where the flow is, as one value rather than booleans that can contradict
    /// each other.
    enum Phase: Equatable {
        /// Refused. Settings can undo it, so the sheet says so.
        case accessDenied
        /// A managed device or Screen Time, which leaves nowhere to send them.
        case accessRestricted
        /// The search ran, and nothing it found is left to add.
        case empty
        case idle
        /// Writing the chosen photos into the hike.
        case importing(completed: Int, total: Int)
        /// The hike could not be read, which says nothing about it. The sheet
        /// offers to ask again, and a save after which the hike can be read
        /// asks by itself — see ``searchAgainIfObsolete(in:)``.
        case readFailed
        case results
        case searching
        /// Neither the route nor any walk along it has a clock to place a
        /// photograph by, so the question was never asked. Distinct from
        /// ``empty``, where it was.
        case unsupported
    }

    private(set) var phase = Phase.idle
    /// What the library last said it would let the app do, or `nil` until a
    /// search has asked. A result under ``PhotoLibraryAccess/limited`` is about
    /// the photos the user shared, and the sheet has to say so.
    private(set) var libraryAccess: PhotoLibraryAccess?
    /// Everything the search turned up, oldest first.
    private(set) var matches: [LibraryPhotoMatch] = []
    /// Which of them the user wants, by local identifier. A photo is selected
    /// as it first arrives.
    var selection: Set<String> = []
    /// Set when at least one chosen photo could not be copied. The rest still
    /// landed.
    private(set) var importFailed = false

    private let reader: any PhotoLibraryReading
    private let work: PhotoDiscoveryWork
    /// Counts searches, so one that a newer search has overtaken writes
    /// nothing.
    @ObservationIgnored private var searchGeneration = 0
    /// What the plan behind ``matches`` was built from. `nil` until a search
    /// has a plan.
    @ObservationIgnored private var fingerprint: HikePhotoSearchPlan.Fingerprint?
    /// What the hiker left out of the offers replaced so far, which the next
    /// one leaves out too.
    @ObservationIgnored private var unticked: Set<String> = []
    /// The one import in flight, held so the sheet can cancel it.
    @ObservationIgnored private var importTask: Task<Int, Never>?

    /// - Parameter work: Replaced only by a suite that watches where the
    ///   search's work runs.
    init(
        reader: some PhotoLibraryReading = PhotosLibraryReader(),
        work: PhotoDiscoveryWork = .standard
    ) {
        self.reader = reader
        self.work = work
    }

    var selectedCount: Int { selection.count }

    /// Whether there is more of the library the user could let this app see.
    var canSelectMorePhotos: Bool { libraryAccess == .limited }

    var canImport: Bool {
        guard case .results = phase else { return false }
        return !selection.isEmpty
    }

    private var isImporting: Bool {
        guard case .importing = phase else { return false }
        return true
    }

    /// Looks through the library for photographs taken during `hike`, leaving
    /// out any already attached. Safe to call again before an earlier search
    /// has ended: only the newest one writes.
    func search(in hike: Hike) async {
        unticked = []
        await runSearch(in: hike)
    }

    /// Searches for a sheet coming up, unless its presentation already has an
    /// answer.
    ///
    /// A rotation builds the sheet again in the other host, and its `.task`
    /// comes here again, where a search would put back every photo the hiker
    /// had unticked. A search the rotation cancelled is still
    /// ``Phase/searching``, and is asked again with the review it carried.
    func searchUnlessAnswered(in hike: Hike) async {
        guard phase == .idle || phase == .searching else { return }
        await runSearch(in: hike)
    }

    private func runSearch(in hike: Hike) async {
        searchGeneration += 1
        let generation = searchGeneration
        // This controller outlives its sheet. Withdraw its previous results
        // before indexing suspends, so reopening cannot import an old selection
        // while the new search is being prepared.
        phase = .searching
        matches = []
        selection = []
        importFailed = false
        fingerprint = nil
        // No plan is a hike the store no longer holds, so nothing is written —
        // see ``PhotoDiscoveryWork/plan(for:)``. A read that failed is not
        // that, and ends where it can be asked again.
        let read: HikePhotoSearchPlan?
        do {
            read = try await work.plan(for: HikePhotoSearchPlan.SourceRead(hike))
        } catch {
            HikePhotoStore.logger.error(
                "Could not read a hike to find its photos: \(error.localizedDescription, privacy: .public)"
            )
            if isCurrent(generation), hike.isAttached { phase = .readFailed }
            return
        }
        guard let plan = read, isCurrent(generation), hike.isAttached else { return }
        fingerprint = plan.fingerprint
        guard !plan.isEmpty else {
            phase = .unsupported
            return
        }
        let access = await reader.requestAccess()
        guard isCurrent(generation) else { return }
        libraryAccess = access
        guard access.allowsReading else {
            phase = access == .restricted ? .accessRestricted : .accessDenied
            return
        }

        let assets = await libraryAssets(in: plan.searchWindows)
        guard isCurrent(generation), hike.isAttached else { return }

        // Asked again after the fetch, which can take seconds: a library the
        // app may no longer read answers with an empty array, and that would
        // tell the user their walk had no photographs.
        let remaining = reader.currentAccess()
        libraryAccess = remaining
        guard remaining.allowsReading else {
            phase = remaining == .restricted ? .accessRestricted : .accessDenied
            return
        }

        let found = await work.matches(
            in: plan,
            of: assets,
            alreadyImported: hike.importedPhotoAssetIdentifiers
        )
        guard isCurrent(generation), hike.isAttached else { return }

        // Last, so every wait above is behind it. A save after this read is the
        // watch's to hear.
        let current = await work.fingerprint(of: HikePhotoSearchPlan.SourceRead(hike))
        guard isCurrent(generation), hike.isAttached else { return }
        guard current == plan.fingerprint else {
            await runSearch(in: hike)
            return
        }
        matches = found
        selection = Set(found.map(\.id)).subtracting(unticked)
        phase = found.isEmpty ? .empty : .results
    }

    /// Whether the search numbered `generation` may still write: not cancelled,
    /// and no newer search has started since.
    private func isCurrent(_ generation: Int) -> Bool {
        !Task.isCancelled && generation == searchGeneration
    }

    /// Keeps the offer true to `hike` for as long as the calling task runs, by
    /// looking again at every save of its store. The sheet starts this when its
    /// first search has ended, and ``StoreSaves/changes`` has an element at
    /// once, so a save between the two is heard.
    ///
    /// It follows the store's notification rather than ``Hike/lineRevision``,
    /// because a line or a walk received from another device posts only the
    /// first.
    func followSaves(of hike: Hike) async {
        guard let container = hike.modelContext?.container else { return }
        let saves = StoreSaves(in: container, store: hike.persistentModelID.storeIdentifier)
        for await _ in saves.changes {
            await searchAgainIfObsolete(in: hike)
        }
    }

    /// Asks again if the hike no longer holds what the offer was built from, or
    /// can be read again after a search that could not read it.
    ///
    /// Nothing while an import runs, which looks for itself and comes back here
    /// when it ends, and nothing while a search has no plan yet. A look that
    /// cannot read the hike leaves the sheet as it is, rather than putting the
    /// spinner up for a read that fails again.
    private func searchAgainIfObsolete(in hike: Hike) async {
        guard !isImporting, hike.isAttached else { return }
        let current = await work.fingerprint(of: HikePhotoSearchPlan.SourceRead(hike))
        guard !Task.isCancelled, !isImporting, hike.isAttached, current != fingerprint,
              fingerprint != nil || phase == .readFailed
        else { return }
        await searchKeepingReview(in: hike)
    }

    /// Looks again under a review already under way: what the hiker unticked
    /// stays unticked, and a photo they have not seen yet arrives ticked.
    private func searchKeepingReview(in hike: Hike) async {
        unticked = unticked.union(matches.map(\.id)).subtracting(selection)
        await runSearch(in: hike)
    }

    /// Asks again after a search that could not read `hike`: the sheet's *Try
    /// Again*. The review carries over, because the search that failed can be
    /// one a save started under a grid the hiker had been through.
    func searchAgain(in hike: Hike) async {
        guard phase == .readFailed, hike.isAttached else { return }
        await runSearch(in: hike)
    }

    /// Everything the library holds in any of `windows`, each asset once.
    ///
    /// One fetch per window, because a trail recorded years ago and walked this
    /// morning has two, and the span between them is every photo the user owns.
    /// Deduplicated by the library's identifier, not the moment: two frames of
    /// a burst share a second.
    private func libraryAssets(
        in windows: [ClosedRange<Date>]
    ) async -> [PhotoLibraryAsset] {
        var found: [PhotoLibraryAsset] = []
        for window in windows {
            guard !Task.isCancelled else { break }
            found += await reader.assets(takenIn: window)
        }
        return Array(found.uniqued(on: \.localIdentifier))
    }

    /// Hands the user the system's own picker for the shared subset, then
    /// searches again with whatever it left the app able to see.
    ///
    /// The search runs whether or not the picker reports a change: it reports
    /// additions only, and can take access away as well. Not under an import,
    /// which works through ``matches`` and closes the sheet on an empty one.
    func selectMorePhotos(
        in hike: Hike,
        from presenter: LimitedLibraryPresenter
    ) async {
        guard canSelectMorePhotos else { return }
        await reader.presentLimitedLibraryPicker(from: presenter)
        guard !Task.isCancelled, !isImporting, hike.isAttached else { return }
        await searchKeepingReview(in: hike)
    }

    func toggle(_ id: String) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    func isSelected(_ id: String) -> Bool { selection.contains(id) }

    func selectAll() { selection = Set(matches.map(\.id)) }

    func deselectAll() { selection = [] }

    /// The review grid's picture for one match.
    func thumbnail(for match: LibraryPhotoMatch) async -> LoadedPhotoImage? {
        await reader.thumbnail(
            for: match.asset.localIdentifier,
            maxPixelSize: Self.thumbnailPixelSize
        )
    }

    /// The same picture, handed to `show` only while the task that asked still
    /// owns the cell. PhotoKit finishes a load that a scroll cancelled; see
    /// ``HikePhotoLoader/thumbnail(for:in:show:)``.
    func thumbnail(for match: LibraryPhotoMatch, show: (LoadedPhotoImage?) -> Void) async {
        let image = await thumbnail(for: match)
        guard !Task.isCancelled else { return }
        show(image)
    }

    /// Runs an import as *the* import, so closing the sheet can stop it. A
    /// `Task` started in a button is owned by nobody, and one left running
    /// would write its tail over the next presentation's search, because this
    /// controller outlives its sheet.
    ///
    /// - Returns: How many landed, or `nil` once the import has been stopped by
    ///   ``cancelImport()`` or ``reset()``, or overtaken by a newer one. A
    ///   stopped import still finishes the copy it was part-way through, and a
    ///   count from it would close a sheet opened since — see
    ///   ``PhotoDiscoverySession/importChosen(into:store:)``.
    @discardableResult func runImport(
        into hike: Hike,
        store: HikePhotoStore = .shared
    ) async -> Int? {
        importTask?.cancel()
        let task = Task { await importSelected(into: hike, store: store) }
        importTask = task
        let landed = await task.value
        guard importTask == task else { return nil }
        importTask = nil
        return landed
    }

    /// Stops an import whose sheet has been closed. What already landed stays,
    /// and the rest is still in the user's library.
    func cancelImport() {
        importTask?.cancel()
        importTask = nil
    }

    /// Puts this controller back where a new one starts, called by
    /// ``PhotoDiscoverySession/start()`` in the tap that presents the sheet.
    /// The sheet's first body pass runs before its `.task` starts a search, and
    /// would otherwise draw what the last presentation left.
    ///
    /// Nothing the last presentation started may write here after this. A
    /// search from *Select More Photos* or *Try Again* runs in its button's own
    /// `Task`, which closing the sheet does not cancel, so it is overtaken
    /// here. The import is cancelled again too, so that this does not depend on
    /// `onDismiss` having come before the tap.
    func reset() {
        searchGeneration += 1
        cancelImport()
        phase = .idle
        libraryAccess = nil
        matches = []
        selection = []
        importFailed = false
        fingerprint = nil
        unticked = []
    }

    /// Copies the chosen photos into `hike`, and returns how many landed.
    /// Reached through ``runImport(into:store:)`` in the app, which is what
    /// cancels it.
    ///
    /// One at a time: each import decodes a full-size asset, and a dozen at
    /// once is a memory spike.
    ///
    /// Stops at the first photograph whose pin the hike has moved on from, and
    /// asks again for whatever did not land.
    @discardableResult func importSelected(
        into hike: Hike,
        store: HikePhotoStore = .shared
    ) async -> Int {
        let chosen = matches.filter { selection.contains($0.id) }
        guard !chosen.isEmpty else { return 0 }
        importFailed = false
        phase = .importing(completed: 0, total: chosen.count)
        // Held here, because ``reset()`` can clear the property under a stopped
        // import, and the copy it is part-way through still lands.
        let offered = fingerprint

        var landed: Set<String> = []
        for match in chosen {
            guard !Task.isCancelled else { break }
            // The user can pop back and delete the hike while this runs.
            guard hike.isAttached else { break }
            let attachment = await attach(match, restingOn: offered, to: hike, store: store)
            if attachment == .stored { landed.insert(match.id) }
            // Asked again on this side of the copy: a cancelled import has no
            // sheet left, and whatever replaced it owns the state written
            // below.
            guard !Task.isCancelled else { break }
            // The rest of the selection was placed on the same plan.
            guard attachment != .obsolete else { break }
            if attachment == .failed { importFailed = true }
            phase = .importing(completed: landed.count, total: chosen.count)
        }

        guard !Task.isCancelled else { return landed.count }
        // Exactly what landed leaves the list, so a sheet left open offers the
        // rest again, anything that failed included.
        matches.removeAll { landed.contains($0.id) }
        selection = selection.subtracting(landed)
        phase = matches.isEmpty ? .empty : .results
        // The watch leaves a running import alone, so a line that came during
        // it is looked for here.
        if !matches.isEmpty { await searchAgainIfObsolete(in: hike) }
        return landed.count
    }

    /// What became of one photograph of a selection.
    private enum Attachment {
        case failed
        /// Left in the library, because its pin no longer describes the hike.
        case obsolete
        case stored
    }

    private func attach(
        _ match: LibraryPhotoMatch,
        restingOn offered: HikePhotoSearchPlan.Fingerprint?,
        to hike: Hike,
        store: HikePhotoStore
    ) async -> Attachment {
        guard let data = await reader.imageData(
            for: match.asset.localIdentifier
        ) else { return .failed }
        var obsolete = false
        let photo = await HikePhotoImport.add(
            data,
            to: hike,
            coordinate: match.coordinate,
            // The moment it was taken, not found: the gallery is ordered by
            // ``HikePhoto/capturedAt``.
            capturedAt: match.asset.createdAt,
            assetLocalIdentifier: match.asset.localIdentifier,
            matchEvidence: match.evidence,
            // Asked once the bytes are on disk, because loading and writing
            // them are waits, and nothing after this answer is one.
            pinStillHolds: {
                guard hike.isAttached else { return true }
                obsolete = await work.fingerprint(of: HikePhotoSearchPlan.SourceRead(hike)) != offered
                return !obsolete
            },
            store: store
        )
        if obsolete { return .obsolete }
        return photo == nil ? .failed : .stored
    }
}
