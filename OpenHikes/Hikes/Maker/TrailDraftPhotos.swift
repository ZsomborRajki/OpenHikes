//
//  TrailDraftPhotos.swift
//  OpenHikes
//
//  Wikimedia Commons photographs of the area the maker's map is showing. Each
//  is a place a stop can go: its card's *Add Stop* is at the camera's own
//  position.
//
//  **Asked for only by *Search this area***, when the *Photos* chip is on
//  (``TrailPlaceFilter/photosShown``), and never on a pan or an open. A
//  second search adds to the first, and one over the same ground asks for the
//  next ones along (``WikimediaCommonsSource``).
//
//  **Not part of the drawing**: nothing here is written down. The files are
//  in a directory of this object's own under the temporary directory, deleted
//  with the drawing and swept whole at the next launch, when none can be
//  wanted.
//
//  **A save keeps the ones its line passes**, by the owner's decision,
//  credited and never offered for publishing (``HikePhoto/isOwn``). *Passes*
//  is within ``CommonsTrailPhotos/corridorMeters``, as for a curated route.
//  See ``TrailDraftPhotoHandOff``.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import os
import SwiftData

@MainActor
@Observable
final class TrailDraftPhotos {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    /// What every search so far found, in the order the searches landed.
    private(set) var photos: [CommonsPhoto] = []

    /// Whether a search is out.
    private(set) var isSearching = false

    /// Where a search asks, or `nil` for a launch that must not: a preview, and
    /// a test launch that named no scenario.
    @ObservationIgnored let source: (any CommonsPhotoSourcing)?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Where every launch's photographs go, one directory per drawing.
    @ObservationIgnored private let root: URL
    /// The directory this drawing's photographs are downloaded into.
    @ObservationIgnored private(set) var directory: URL
    /// Where a save's photographs go, and what the copy missed. Held here
    /// because this outlives the drawing, which a save throws away before the
    /// copy has finished.
    @ObservationIgnored let photoCopy: TrailDraftPhotoCopy

    /// - Parameter root: where the directories go. A suite passes its own, so
    ///   that two never sweep each other's.
    init(
        source: (any CommonsPhotoSourcing)? = nil,
        root: URL = FileManager.default.temporaryDirectory
            .appending(path: "TrailDraftPhotos", directoryHint: .isDirectory),
        photoCopy: TrailDraftPhotoCopy = TrailDraftPhotoCopy()
    ) {
        self.source = source
        self.root = root
        self.photoCopy = photoCopy
        directory = StagedFiles.freshDirectory(in: root)
        StagedFiles.sweep(root, keeping: directory)
    }

    nonisolated deinit { /* intentionally empty */ }

    /// Whether this launch can ask at all.
    var isAvailable: Bool { source != nil }

    /// The photograph whose downloaded copy is at `fileURL`, which is how the
    /// map and the card name one.
    func photo(at fileURL: URL) -> CommonsPhoto? {
        photos.first { $0.fileURL == fileURL }
    }

    /// Asks for the photographs taken in `area`. Refused while a search is out.
    /// Answers whether it asked.
    @discardableResult func search(in area: CommunitySearchArea) -> Bool {
        guard let source, !isSearching else { return false }
        isSearching = true
        let target = directory
        let shown = Set(photos.map(\.credit.license.sourceURL))
        task = Task { [weak self] in
            let found: [CommonsPhoto]
            do {
                found = try await source.photos(in: area, avoiding: shown, downloadingInto: target)
            } catch {
                if !RequestCancellation.covers(error) {
                    Self.logger.info(
                        "A photo search found nothing: \(error.localizedDescription, privacy: .public)"
                    )
                }
                found = []
            }
            guard let self, !Task.isCancelled else { return }
            receive(found, into: target)
        }
        return true
    }

    /// Drops a search in flight and keeps what is already found.
    func cancelSearch() {
        task?.cancel()
        task = nil
        if isSearching { isSearching = false }
    }

    /// Forgets every photograph and deletes their files.
    func clear() {
        cancelSearch()
        if !photos.isEmpty { photos = [] }
        StagedFiles.remove(directory)
        directory = StagedFiles.freshDirectory(in: root)
    }

    /// Takes a photograph the *Community* tab found onto this drawing's map
    /// (``TrailDraftController/plan(to:)``).
    ///
    /// The file is copied into this drawing's directory, because the tab's next
    /// search deletes the one it came from. Nothing happens for a photograph
    /// already here, by its Commons page, or when the copy fails: the
    /// destination is still set.
    @discardableResult func adopt(_ photo: CommonsPhoto) -> Task<Void, Never> {
        let page = photo.credit.license.sourceURL
        let target = directory
        return Task { [weak self] in
            guard self?.photos.contains(where: { $0.credit.license.sourceURL == page }) == false,
                  let copy = await Self.copy(photo.fileURL, into: target),
                  let self,
                  // Cleared while the copy was being made.
                  target == directory,
                  !photos.contains(where: { $0.credit.license.sourceURL == page })
            else { return }
            var adopted = photo
            adopted.fileURL = copy
            photos.append(adopted)
        }
    }

    /// Hands every photograph found to whatever copies them into the hike, and
    /// forgets them here without deleting their files, which the hand-off owns
    /// now. `nil` when there are none.
    ///
    /// Taken before the drawing is discarded, which would delete the files
    /// mid-copy. Which of them the line passes is worked out later, off the
    /// main actor (``TrailDraftPhotoHandOff/placed(along:)``): a save with no
    /// photographs must not even read the line.
    func handOff() -> TrailDraftPhotoHandOff? {
        cancelSearch()
        guard !photos.isEmpty else { return nil }
        let handOff = TrailDraftPhotoHandOff(photos: photos, directory: directory)
        photos = []
        directory = StagedFiles.freshDirectory(in: root)
        return handOff
    }

    /// The photographs whose camera stood within
    /// ``CommonsTrailPhotos/corridorMeters`` of `route`, each pinned onto the
    /// line, in walking order.
    nonisolated static func onTrail(_ photos: [CommonsPhoto], along route: [RouteCoordinate]) -> [CommonsPhoto] {
        // Each photograph stands in by its position in the list, which the
        // placement only reads back.
        let candidates = photos.indices.compactMap { index in
            photos[index].pin.coordinate.map { coordinate in
                CommonsPhotoCandidate(pageID: index, latitude: coordinate.latitude, longitude: coordinate.longitude)
            }
        }
        // Before the profile, which indexes the whole line.
        guard route.count > 1, !candidates.isEmpty else { return [] }
        return CommonsTrailPhotos.placed(candidates, on: RouteProfile(route: route))
            .sorted { $0.distanceAlongRoute < $1.distanceAlongRoute }
            .map { placed in
                var photo = photos[placed.pageID]
                photo.pin = CommunityPhotoPin(capturedAt: photo.pin.capturedAt, coordinate: placed.coordinate)
                return photo
            }
    }

    private func receive(_ found: [CommonsPhoto], into target: URL) {
        isSearching = false
        // Landed in a directory that has since been cleared.
        guard target == directory else { return }
        let held = Set(photos.map(\.fileURL))
        let added = found.filter { !held.contains($0.fileURL) }
        guard !added.isEmpty else { return }
        photos += added
    }

    /// A copy of `file` in `directory`, or `nil` when it could not be made.
    @concurrent
    nonisolated private static func copy(_ file: URL, into directory: URL) async -> URL? {
        let manager = FileManager.default
        let copy = directory.appending(path: "adopted-\(UUID().uuidString)-\(file.lastPathComponent)")
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            try manager.copyItem(at: file, to: copy)
            return copy
        } catch {
            return nil
        }
    }
}

/// The photographs a saved trail passes, on their way into the hike.
nonisolated struct TrailDraftPhotoHandOff: Sendable {
    let photos: [CommonsPhoto]
    /// Where their files are, deleted once they are copied or let go.
    let directory: URL

    /// The photographs `route` passes, pinned onto it, in a hand-off that keeps
    /// this one's files, or `nil`, with the files deleted, when it passes none.
    /// Off the main actor, because placing them indexes the whole line.
    @concurrent
    func placed(along route: [RouteCoordinate]) async -> Self? {
        let kept = TrailDraftPhotos.onTrail(photos, along: route)
        guard !kept.isEmpty else {
            discard()
            return nil
        }
        return Self(photos: kept, directory: directory)
    }

    /// Copies each photograph onto `hike` that it does not already hold, by
    /// Commons page. Answers the ones that were refused or could not be read,
    /// as a hand-off whose files are still on disk for another try
    /// (``TrailDraftPhotoCopy``), or `nil`, with the files deleted, when
    /// nothing is left to copy.
    @MainActor
    func attach(
        to hike: Hike,
        store: HikePhotoStore = .shared,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> Self? {
        var missed: [CommonsPhoto] = []
        // Each picture asks whether the hike is still there: it can be deleted
        // while a dozen are being copied.
        for photo in photos {
            let copied = await CommonsPhotoImport.add(
                photo,
                to: hike,
                store: store,
                save: save
            )
            if !copied { missed.append(photo) }
        }
        // A hike deleted part way has nowhere for a retry to put anything.
        guard hike.isAttached, !missed.isEmpty else {
            discard()
            return nil
        }
        return Self(photos: missed, directory: directory)
    }

    /// Deletes the downloaded files, once nothing is left to copy or the hiker
    /// lets the missing ones go.
    func discard() {
        StagedFiles.remove(directory)
    }
}
