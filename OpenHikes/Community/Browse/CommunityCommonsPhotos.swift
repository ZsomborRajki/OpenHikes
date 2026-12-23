//
//  CommunityCommonsPhotos.swift
//  OpenHikes
//
//  Wikimedia Commons photographs of the area the *Community* tab last asked
//  about.
//
//  Asked by the tab's own questions, about the part of the area the map is
//  showing: ``CommunityBrowser/photoArea(of:showing:)``. A refill after a block
//  and a pan ask nothing. Each answer replaces the last, as the rows do.
//
//  The trail maker's *Photos* chip decides here too
//  (``TrailPlaceFilter/photosShown``): with it off, nothing is asked and
//  nothing is drawn.
//
//  The files live under the temporary directory, a fresh directory per answer.
//  The one before is kept until the next lands, because a photograph's screen
//  may still be reading it. All of them are inside one directory of this
//  launch's, the only one the sweep at launch keeps.
//
//  A screen can outlive two answers, and its file with them, so it asks
//  ``usable(_:)`` again as each lands.
//

import Foundation
import Observation
import OpenHikesData
import os

@MainActor
@Observable
final class CommunityCommonsPhotos {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// What the last answered search found, nearest the middle of its area
    /// first.
    private(set) var photos: [CommonsPhoto] = []

    /// Counts the answers that landed and the clears, each of which can delete
    /// a file an open screen is showing. ``CommonsPhotoView`` runs
    /// ``usable(_:)`` again when it changes.
    private(set) var revision = 0

    /// Where a search asks, or `nil` for a launch that must not. See
    /// ``OpenHikesModel/makeTrailPhotoSource()``.
    @ObservationIgnored let source: (any CommonsPhotoSourcing)?
    /// The maker's chips, whose *Photos* is this feature's switch too.
    @ObservationIgnored let filter: TrailPlaceFilter
    /// Whether the maker is up, which draws photographs of its own.
    @ObservationIgnored private let isHidden: () -> Bool
    @ObservationIgnored private var task: Task<Void, Never>?
    /// This launch's directory, which every answer's goes inside.
    @ObservationIgnored private let launch: URL
    /// The directory ``photos`` are in.
    @ObservationIgnored private(set) var directory: URL
    /// The answer before, kept until the next one lands.
    @ObservationIgnored private var retired: URL?
    /// Where ``usable(_:)`` downloads to. Deleted by ``clear()`` and by the
    /// next launch's sweep, never by an answer landing.
    @ObservationIgnored private var restored: URL
    /// The downloads ``usable(_:)`` has out, by Commons page, so that asking
    /// twice makes one request.
    @ObservationIgnored private var restoring: [URL: Task<CommonsPhoto?, Never>] = [:]
    /// What those downloads brought back, by Commons page. The files are in
    /// ``restored`` and go with it.
    @ObservationIgnored private var restoredCopies: [URL: CommonsPhoto] = [:]

    /// - Parameters:
    /// - isHidden: Observed through whatever it reads, so the map hears about
    ///   the maker opening.
    /// - root: Where the directories go. A suite passes its own, so that two
    ///   never sweep each other's.
    init(
        source: (any CommonsPhotoSourcing)? = nil,
        filter: TrailPlaceFilter = TrailPlaceFilter(defaults: nil),
        isHidden: @escaping () -> Bool = { false },
        root: URL = FileManager.default.temporaryDirectory
            .appending(path: "CommunityCommonsPhotos", directoryHint: .isDirectory)
    ) {
        self.source = source
        self.filter = filter
        self.isHidden = isHidden
        launch = StagedFiles.freshDirectory(in: root)
        directory = StagedFiles.freshDirectory(in: launch)
        restored = StagedFiles.freshDirectory(in: launch)
        // Not one with nowhere to ask, as every suite's browser is: it would
        // sweep the live one's files.
        if source != nil { StagedFiles.sweep(root, keeping: launch) }
    }

    nonisolated deinit { /* intentionally empty */ }

    /// What the map draws: the photographs, while the *Photos* chip is on and
    /// the maker is not up.
    var shown: [CommonsPhoto] {
        filter.photosShown && !isHidden() ? photos : []
    }

    /// Asks what was photographed in `area`, superseding a search still out.
    /// With the *Photos* chip off it forgets what was found.
    func search(in area: CommunitySearchArea) {
        guard let source else { return }
        guard filter.photosShown else {
            clear()
            return
        }
        task?.cancel()
        // A directory per search, so that a superseded one still writing cannot
        // put a file beside the answer that replaced it.
        let target = StagedFiles.freshDirectory(in: launch)
        task = Task { [weak self] in
            let found: [CommonsPhoto]
            do {
                found = try await source.photos(in: area, avoiding: [], downloadingInto: target)
            } catch {
                if !RequestCancellation.covers(error) {
                    Self.logger.info(
                        "An area's photo search found nothing: \(error.publicLogText, privacy: .public)"
                    )
                }
                found = []
            }
            guard let self, !Task.isCancelled else {
                StagedFiles.remove(target)
                return
            }
            receive(found, in: target)
        }
    }

    /// Forgets every photograph and deletes their files.
    func clear() {
        task?.cancel()
        task = nil
        if !photos.isEmpty { photos = [] }
        StagedFiles.remove(directory)
        if let retired { StagedFiles.remove(retired) }
        retired = nil
        directory = StagedFiles.freshDirectory(in: launch)
        for download in restoring.values { download.cancel() }
        restoring = [:]
        restoredCopies = [:]
        StagedFiles.remove(restored)
        restored = StagedFiles.freshDirectory(in: launch)
        revision += 1
    }

    /// `photo` with a file that is still on disk, or `nil` when there is none
    /// to be had: the same Commons page in the newest answer, a copy already
    /// downloaded again, or the thumbnail downloaded again.
    ///
    /// Which files are gone is read off the directories this holds, not off the
    /// disk: the deletes run off the main actor, so a file can still be there
    /// for a moment.
    func usable(_ photo: CommonsPhoto) async -> CommonsPhoto? {
        let folder = photo.fileURL.deletingLastPathComponent().path
        if [directory, retired, restored].contains(where: { $0?.path == folder }) { return photo }
        let page = photo.credit.license.sourceURL
        if let again = photos.first(where: { $0.credit.license.sourceURL == page }) { return again }
        if let kept = restoredCopies[page] { return kept }
        if let pending = restoring[page] { return await pending.value }
        guard let source else { return nil }
        let target = restored
        let fetching = Task { try? await source.download(photo, into: target) }
        restoring[page] = fetching
        let fetched = await fetching.value
        if restoring[page] == fetching { restoring[page] = nil }
        // Cleared while it was out: the copy went with the directory.
        guard target == restored else { return nil }
        if let fetched { restoredCopies[page] = fetched }
        return fetched
    }

    /// Waits for the search that is out, if any: what a suite waits on.
    func settle() async {
        await task?.value
    }

    private func receive(_ found: [CommonsPhoto], in target: URL) {
        task = nil
        // An empty answer replaces the last one too: the old pictures are of
        // somewhere else.
        if let retired { StagedFiles.remove(retired) }
        retired = directory
        directory = target
        if photos != found { photos = found }
        revision += 1
    }
}
