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
//  Commons has answered: when a photograph is copied, or when the whole line
//  was asked about and none was found. A question Commons could not answer is
//  not an answer (``CommonsRouteFailure``), and neither is one whose every
//  photograph failed to be kept, so a hike opened without a signal is asked
//  about again the next time it is opened. Two devices opening the same hike
//  before either's answer has synced can both copy the same photographs;
//  each copy is credited, and the gallery deletes either.
//
//  ## Once per opening, and per line
//
//  Held by the hike's ``HikeDetailInteraction``, which lives as long as the
//  hike's screens are on the sheet's stack, rather than by the photo section,
//  which a turn of the phone builds again in the other host. So a turn does
//  not start the dozen geosearches again, and a question that failed is not
//  asked again until the hike is opened again.
//
//  A question is about the line it was asked along. An edit, or a line synced
//  in from another device, withdraws it, and what it finds after that is
//  kept nowhere: a photograph pinned to a stretch the edit took away, or an
//  answer of none about a line it never searched, would be wrong about the
//  hike. The new line is asked about instead, if the hike is still owed it.
//
//  The hike's screens leaving the stack end the question
//  (``SheetPresentation`` calls ``end()``): it would otherwise go on sending
//  the hiker's line to Wikimedia for a screen nobody has open, because a
//  pop keeps the interaction aside until the next change of path — see
//  ``SheetRetained``. What landed by then stays.
//
//  ## Unless the hiker turns it off
//
//  *Add Photos from Wikimedia Commons*, on the Photos settings page, is on
//  until the hiker turns it off (``SettingsKey/commonsPhotosEnabled``).
//  Off, nothing is asked, and a question already out is withdrawn. The
//  question watches the switch itself for as long as it is out, rather than
//  leaving that to the photo section: the section may be covered by a screen
//  pushed over it, *Places Around Trail* say, while the switch is turned off
//  on another device, and every stretch still to be asked about would go to
//  Wikimedia. Nothing it finds after the switch goes off is kept either. The hike is not written down as answered, so turning
//  the switch on again gives it the question: at once, if this opening had
//  not asked yet, and otherwise at the next.
//
//  ## As each one lands
//
//  The source reports each photograph as it lands (``CommonsRouteProgress``),
//  and each is copied onto the hike then, so the strip and the map's pins fill
//  in one by one, the way the curated preview's do. The heading carries the
//  same spinner while the question is out. A photograph the hiker deletes
//  while the rest are landing stays deleted: the answer, which holds every
//  photograph again, copies only those not dealt with as they landed.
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
        /// Whether the hiker's switch is on — see
        /// ``SettingsKey/commonsPhotosEnabled``.
        let isEnabled: Bool
        /// Whether that line's hike is owed the question, with the switch on.
        /// False until the line has landed.
        let isOwed: Bool

        init(hike: Hike, line: ShownLine, isEnabled: Bool) {
            lineRevision = line.revision
            self.isEnabled = isEnabled
            isOwed = isEnabled && (line.current.map { HikeCommonsPhotos.isOwed(hike, along: $0.route) } ?? false)
        }
    }

    /// The line a question is about.
    struct Line {
        let route: [RouteCoordinate]
        /// Which of the screen's lines this is — see ``ShownLine/revision``.
        let revision: Int
        /// Whether the screen still shows this line, asked before each
        /// photograph is kept and before an answer is written down.
        let holds: @MainActor () -> Bool

        init(route: [RouteCoordinate], revision: Int, holds: @escaping @MainActor () -> Bool) {
            self.route = route
            self.revision = revision
            self.holds = holds
        }

        /// The line `shown` has on screen, or `nil` before one has landed.
        /// It holds while it is still the line on screen and no edit to it
        /// has been heard — see ``ShownLine/isSettled``.
        init?(shown: ShownLine) {
            guard let current = shown.current else { return nil }
            let landed = shown.revision
            self.init(route: current.route, revision: landed) {
                shown.revision == landed && shown.isSettled
            }
        }
    }

    /// Whether a question is out, which the photo section's heading shows.
    private(set) var isSearching = false

    /// The question out, if any. Readable so a suite can wait on it.
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    /// What watches the hiker's switch while the question is out, and
    /// withdraws it the moment the switch reads off.
    @ObservationIgnored private var switchWatch: Task<Void, Never>?
    /// Which line this opening last asked about, answered or not.
    @ObservationIgnored private var askedRevision: Int?
    /// Counts the questions, so one withdrawn does not take down the spinner
    /// of the one asked after it.
    @ObservationIgnored private var questions = 0
    /// Whether the hike's screens have left the stack — see ``end()``.
    @ObservationIgnored private var hasEnded = false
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

    /// Cancels a question still out. The task holds the hike and not this
    /// object, which is what lets this run.
    isolated deinit {
        task?.cancel()
        switchWatch?.cancel()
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

    /// Asks Commons for the photographs along `line`, `hike`'s line as its
    /// screen read it, and copies each onto the hike as it lands — if the
    /// hike is owed the question, the switch is on, this launch may ask, and
    /// this opening has not asked about this line yet. A question about
    /// another line is withdrawn first, owed or not.
    ///
    /// - Parameter isOn: The hiker's switch, read when the question is asked,
    ///   watched while it is out, and read again before each photograph is
    ///   kept — see ``SettingsKey/commonsPhotosEnabled``. It is watched as
    ///   `@Observable` state, so it reads one. A suite about something else
    ///   leaves it out.
    /// - Returns: The question, for a suite to wait on, or `nil` when none
    ///   was asked.
    @discardableResult func searchIfOwed(
        _ hike: Hike,
        along line: Line,
        while isOn: @escaping @MainActor @Sendable () -> Bool = { true }
    ) -> Task<Void, Never>? {
        withdraw(unlessAbout: line.revision)
        guard !hasEnded, isOn(), askedRevision != line.revision, Self.isOwed(hike, along: line.route),
              let source = makeSource()
        else { return nil }
        askedRevision = line.revision
        questions += 1
        let number = questions
        isSearching = true
        let directory = StagedFiles.freshDirectory(in: root)
        if root == Self.defaultRoot, !Self.sweptDefaultRoot {
            Self.sweptDefaultRoot = true
            StagedFiles.sweep(root, keeping: directory)
        }
        let copier = Copier(
            hike: hike,
            line: line,
            isOn: isOn,
            store: store,
            libraryWriter: libraryWriter,
            save: save
        )
        let question = Task { [weak self] in
            await copier.copy(from: source, into: directory)
            StagedFiles.remove(directory)
            self?.finished(number)
        }
        task = question
        switchWatch = Task { [weak self] in
            for await isStillOn in observedValues(isOn) where !isStillOn {
                self?.switchedOff(number)
                return
            }
        }
        return question
    }

    /// Withdraws the question out, if it was asked about a line other than
    /// the one at `revision`: the screen's line has changed, and what it
    /// finds would be about the old one.
    func withdraw(unlessAbout revision: Int) {
        guard isSearching, askedRevision != revision else { return }
        stop()
    }

    /// Withdraws the question out, whatever it is about: the hiker turned the
    /// switch off. The hike is not written down as answered. This opening
    /// does not ask the withdrawn question again; one it never asked, it asks
    /// if the switch comes back on while the hike is up.
    func withdraw() {
        stop()
    }

    /// The hike's screens have left the sheet's stack: withdraws the question
    /// out, and asks nothing more. Called when ``SheetPresentation`` lets go
    /// of the hike's ``HikeDetailInteraction`` — see this file's header.
    func end() {
        hasEnded = true
        stop()
    }

    private func stop() {
        task?.cancel()
        task = nil
        switchWatch?.cancel()
        switchWatch = nil
        if isSearching { isSearching = false }
    }

    private func finished(_ question: Int) {
        guard question == questions, isSearching else { return }
        switchWatch?.cancel()
        switchWatch = nil
        isSearching = false
    }

    /// The switch read off while `question` was out: withdraws it, unless
    /// another has been asked since.
    private func switchedOff(_ question: Int) {
        guard question == questions, isSearching else { return }
        stop()
    }
}

// MARK: - The question

private extension HikeCommonsPhotos {
    /// One question's work, apart from the object that asked it so the task
    /// holds no reference to that — see the deinit.
    @MainActor
    final class Copier {
        private let hike: Hike
        private let line: Line
        private let isOn: @MainActor () -> Bool
        private let store: HikePhotoStore
        private let libraryWriter: any PhotoLibraryWriting
        private let save: @MainActor (ModelContext) throws -> Void
        /// The Commons pages dealt with so far, so a photograph is copied
        /// once at most — and one the hiker deleted after it landed is not
        /// copied again from the answer.
        private var handled: Set<URL> = []

        init(
            hike: Hike,
            line: Line,
            isOn: @escaping @MainActor () -> Bool,
            store: HikePhotoStore,
            libraryWriter: any PhotoLibraryWriting,
            save: @escaping @MainActor (ModelContext) throws -> Void
        ) {
            self.hike = hike
            self.line = line
            self.isOn = isOn
            self.store = store
            self.libraryWriter = libraryWriter
            self.save = save
        }

        nonisolated deinit { /* intentionally empty */ }

        func copy(from source: any CommonsPhotoSourcing, into directory: URL) async {
            let found: [CommonsPhoto]
            do {
                found = try await source.photos(along: line.route, downloadingInto: directory) { @MainActor progress in
                    guard case .landed(_, let photo?) = progress else { return }
                    await self.add(photo)
                }
            } catch {
                if !RequestCancellation.covers(error) {
                    HikeCommonsPhotos.logger.info(
                        "Commons gave no answer for a hike: \(error.localizedDescription, privacy: .public)"
                    )
                }
                return
            }
            // Each one again, for a source that reports nothing as it goes.
            for photo in found {
                await add(photo)
            }
            // Asked about whole, and none found: an answer too. Photographs
            // found are one only once one of them is on the hike.
            if found.isEmpty { markAsked() }
        }

        /// Whether what this question finds may still be kept: it has not
        /// been withdrawn, the switch is still on, and the line on screen is
        /// the one it asked along.
        private var isCurrent: Bool { !Task.isCancelled && isOn() && line.holds() }

        /// Copies `photo` onto the hike, unless it was dealt with already, and
        /// counts Commons as having answered once it is on it.
        private func add(_ photo: CommonsPhoto) async {
            guard isCurrent, handled.insert(photo.credit.license.sourceURL).inserted else { return }
            let copied = await CommonsPhotoImport.add(
                photo,
                to: hike,
                // The pin was worked out from the line asked along, and an
                // edit can land while the file is written.
                pinStillHolds: { self.isCurrent },
                store: store,
                libraryWriter: libraryWriter,
                save: { try self.save($0) }
            )
            if copied { markAsked() }
        }

        /// Writes down that Commons has answered for the hike, unless it
        /// already has, the hike has gone, or the answer is about a line the
        /// screen no longer shows. A refused save puts it back, so the next
        /// opening asks again.
        private func markAsked() {
            guard isCurrent, hike.isAttached, !hike.commonsPhotosAsked, let context = hike.modelContext else { return }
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
