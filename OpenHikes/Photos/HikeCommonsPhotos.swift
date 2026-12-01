//
//  HikeCommonsPhotos.swift
//  OpenHikes
//
//  Wikimedia Commons' photographs along a hike that has none, asked for the
//  first time its screen is opened and copied into it.
//
//  The owner's call of 2026-12-01: a GPX from Komoot, a recording, a drawn
//  trail, any hike in the library with no photographs is given what Commons
//  has along its line, kept as *Add to My Hikes* keeps a curated route's, so
//  each copy is credited, pinned onto the line and never offered for
//  publishing — see ``CommonsPhotoImport``. A hiker who does not want one
//  deletes it from the gallery, as any photograph.
//
//  ## Once, across every device
//
//  ``Hike/commonsPhotosAsked`` is mirrored. Kept on the device instead, a
//  second device opening the hike, or this one after a reinstall, would ask
//  again and bring back the photographs the hiker had deleted. It is set when
//  Commons has answered: when the first photograph is copied, or when the
//  whole line was asked about and none was found. A question Commons could
//  not answer is not an answer (``CommonsRouteFailure``), so a hike opened
//  without a signal is asked about again the next time it is opened. Two
//  devices opening the same hike before either's answer has synced can both
//  copy the same photographs; each copy is credited, and the gallery deletes
//  either.
//
//  ## Once per opening
//
//  Held by the hike's ``HikeDetailInteraction``, which lives as long as the
//  hike's screens are on the sheet's stack, rather than by the photo section,
//  which a turn of the phone builds again in the other host. So a turn does
//  not start the dozen geosearches again, and a question that failed is not
//  asked again until the hike is opened again. Popping the hike's screen
//  cancels it: what landed by then stays.
//
//  ## As each one lands
//
//  The source reports each photograph as it lands (``CommonsRouteProgress``),
//  and each is copied onto the hike then, so the strip and the map's pins fill
//  in walking order's slots one by one, the way the curated preview's do. The
//  heading carries the same spinner while the question is out.
//
//  ## What it sends
//
//  The line's stretches, to Wikimedia, which for a hike of the hiker's own is
//  where they walked or mean to. The privacy policy says so. Nothing is asked
//  over Low Data Mode (``WikimediaSession``), and no suite asks at all — see
//  ``OpenHikesModel/makeHikeCommonsPhotoSource()``.
//

import Foundation
import Observation
import OpenHikesData
import os
import SwiftData

@MainActor
@Observable
final class HikeCommonsPhotos {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Photos")

    /// What the photo section keys its request on, and so when it asks: once
    /// the line has landed and turns out to be owed a question, and again for
    /// each new line — see ``HikeElevationFill/Request``, the same shape.
    struct Request: Equatable {
        /// The ``ShownLine/revision`` of the line on screen.
        let lineRevision: Int
        /// Whether that line's hike is owed the question. False until the
        /// line has landed.
        let isOwed: Bool

        init(hike: Hike, line: ShownLine) {
            lineRevision = line.revision
            isOwed = line.current.map { HikeCommonsPhotos.isOwed(hike, along: $0.route) } ?? false
        }
    }

    /// Whether a question is out, which the photo section's heading shows.
    private(set) var isSearching = false

    /// The question out, if any. Readable so a suite can wait on it.
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    /// Whether this opening of the hike has asked, answered or not.
    @ObservationIgnored private var hasAsked = false
    /// Where a question asks, resolved when one is asked rather than when the
    /// hike's screen is built, which happens far more often.
    @ObservationIgnored private let makeSource: @MainActor () -> (any CommonsPhotoSourcing)?
    /// Where the downloads go, a directory per question under it.
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let store: HikePhotoStore
    @ObservationIgnored private let libraryWriter: any PhotoLibraryWriting
    @ObservationIgnored private let save: @MainActor (ModelContext) throws -> Void

    /// Whether this launch has swept what an earlier one left under the
    /// default root — see ``StagedFiles/sweep(_:keeping:)``.
    private static var sweptDefaultRoot = false

    /// - Parameter root: Where the downloads go. A suite passes one of its
    ///   own, which is never swept.
    init(
        source: @escaping @MainActor () -> (any CommonsPhotoSourcing)? = OpenHikesModel.makeHikeCommonsPhotoSource,
        root: URL? = nil,
        store: HikePhotoStore = .shared,
        libraryWriter: any PhotoLibraryWriting = PhotoLibraryWriter(),
        save: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }
    ) {
        makeSource = source
        self.root = root ?? Self.defaultRoot
        self.store = store
        self.libraryWriter = libraryWriter
        self.save = save
    }

    /// Cancels a question still out, so popping the hike's screen ends it.
    /// The task holds the hike and not this object, which is what lets this
    /// run.
    isolated deinit {
        task?.cancel()
    }

    private static var defaultRoot: URL {
        FileManager.default.temporaryDirectory.appending(path: "HikeCommonsPhotos", directoryHint: .isDirectory)
    }

    /// Whether `hike` is owed the question, along `route`, the line its
    /// screen read off the main actor: a hike in the store, not being
    /// recorded, with no photographs, a line, and no answer from Commons yet.
    static func isOwed(_ hike: Hike, along route: [RouteCoordinate]) -> Bool {
        // In this order: a detached row's decoded columns trap — see
        // ``HikeDeletion``.
        hike.isAttached && !hike.isRecording && !hike.commonsPhotosAsked && route.count > 1 && hike.photos.isEmpty
    }

    /// Asks Commons for the photographs along `route`, `hike`'s line as its
    /// screen read it, and copies each onto the hike as it lands — if the
    /// hike is owed the question, this launch may ask, and this opening has
    /// not asked yet.
    ///
    /// - Returns: The question, for a suite to wait on, or `nil` when none
    ///   was asked.
    @discardableResult func searchIfOwed(_ hike: Hike, along route: [RouteCoordinate]) -> Task<Void, Never>? {
        guard !hasAsked, Self.isOwed(hike, along: route), let source = makeSource() else { return nil }
        hasAsked = true
        isSearching = true
        let directory = StagedFiles.freshDirectory(in: root)
        if root == Self.defaultRoot, !Self.sweptDefaultRoot {
            Self.sweptDefaultRoot = true
            StagedFiles.sweep(root, keeping: directory)
        }
        let copier = Copier(store: store, libraryWriter: libraryWriter, save: save)
        let question = Task { [weak self] in
            await copier.copy(along: route, from: source, into: directory, onto: hike)
            StagedFiles.remove(directory)
            self?.isSearching = false
        }
        task = question
        return question
    }
}

// MARK: - The question

private extension HikeCommonsPhotos {
    /// The question's work, apart from the object that started it so the task
    /// holds no reference to that — see the deinit.
    struct Copier {
        let store: HikePhotoStore
        let libraryWriter: any PhotoLibraryWriting
        let save: @MainActor (ModelContext) throws -> Void

        func copy(
            along route: [RouteCoordinate],
            from source: any CommonsPhotoSourcing,
            into directory: URL,
            onto hike: Hike
        ) async {
            let found: [CommonsPhoto]
            do {
                found = try await source.photos(along: route, downloadingInto: directory) { @MainActor progress in
                    guard case .landed(_, let photo?) = progress, !Task.isCancelled else { return }
                    await add(photo, to: hike)
                }
            } catch {
                if !RequestCancellation.covers(error) {
                    HikeCommonsPhotos.logger.info(
                        "Commons gave no answer for a hike: \(error.localizedDescription, privacy: .public)"
                    )
                }
                return
            }
            guard !Task.isCancelled else { return }
            // Each one again, for a source that reports nothing as it goes;
            // those already copied are held, and copy nothing.
            for photo in found {
                guard !Task.isCancelled else { return }
                await add(photo, to: hike)
            }
            // Asked about whole, and none found: an answer too.
            guard !Task.isCancelled else { return }
            markAsked(hike)
        }

        /// Copies `photo` onto `hike`, and counts Commons as having answered
        /// once the first is on it.
        private func add(_ photo: CommonsPhoto, to hike: Hike) async {
            let copied = await CommonsPhotoImport.add(
                photo,
                to: hike,
                store: store,
                libraryWriter: libraryWriter,
                save: { try save($0) }
            )
            if copied { markAsked(hike) }
        }

        /// Writes down that Commons has answered for `hike`, unless it already
        /// has or the hike has gone. A refused save puts it back, so the next
        /// opening asks again.
        private func markAsked(_ hike: Hike) {
            guard hike.isAttached, !hike.commonsPhotosAsked, let context = hike.modelContext else { return }
            hike.commonsPhotosAsked = true
            do {
                try save(context)
            } catch {
                // Only this change. The shared context's other pending edits
                // are not this question's to throw away.
                hike.commonsPhotosAsked = false
                HikeCommonsPhotos.logger.error(
                    "A hike's Commons answer could not be saved: \(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }
}
