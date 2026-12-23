//
//  HikeCommonsPhotos.swift
//  OpenHikes
//
//  Wikimedia Commons' photographs along a hike that has none, asked for the
//  first time its screen is opened and copied into it by
//  ``CommonsPhotoImport``.
//
//  - Once, across every device: ``Hike/commonsPhotosAsked`` is mirrored, or a
//    second device would bring back the photographs the hiker deleted. It is
//    set only once Commons has answered, with a photograph copied or the whole
//    line asked about and none found. A question Commons could not answer
//    (``CommonsRouteFailure``) is asked again at the next opening.
//  - Held by the hike's ``HikeDetailInteraction``, so a rotation does not start
//    the dozen geosearches again.
//  - A question is about the line it was asked along. A changed line, the
//    hike's screens leaving the stack or the hiker's switch
//    (``SettingsSwitch/commonsPhotos``) turned off withdraws it, and what it
//    finds after that is kept nowhere.
//  - It sends the line's stretches to Wikimedia, which can be where the hiker
//    walked, and the privacy policy says so. Nothing is asked over Low Data
//    Mode (``WikimediaSession``) or by a suite
//    (``OpenHikesModel/makeHikeCommonsPhotoSource()``).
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

    /// What the photo section keys its request on: once the line has landed and
    /// is owed a question, and again for each new line.
    struct Request: Equatable {
        /// The ``ShownLine/revision`` of the line on screen.
        let lineRevision: Int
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
        let revision: Int
        /// Whether the screen still shows this line, asked before each
        /// photograph is kept and before an answer is written down.
        let holds: @MainActor () -> Bool

        init(route: [RouteCoordinate], revision: Int, holds: @escaping @MainActor () -> Bool) {
            self.route = route
            self.revision = revision
            self.holds = holds
        }

        /// The line `shown` has on screen, or `nil` before one has landed. It
        /// holds until an edit to it has been heard — see
        /// ``ShownLine/isSettled``.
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
    /// Withdraws the question the moment the hiker's switch reads off. Here
    /// rather than in the photo section, which a pushed screen can cover while
    /// the switch is turned off on another device.
    @ObservationIgnored private var switchWatch: Task<Void, Never>?
    /// Which line this opening last asked about, answered or not.
    @ObservationIgnored private var askedRevision: Int?
    /// Counts the questions, so one withdrawn does not take down the spinner of
    /// the one asked after it.
    @ObservationIgnored private var questions = 0
    /// Whether the hike's screens have left the stack — see ``end()``.
    @ObservationIgnored private var hasEnded = false
    /// Where a question asks, resolved when one is asked rather than each time
    /// the hike's screen is built.
    @ObservationIgnored private let makeSource: @MainActor () -> (any CommonsPhotoSourcing)?
    /// Where the downloads go, a directory per question under it.
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let store: HikePhotoStore
    @ObservationIgnored private let save: @MainActor (ModelContext) throws -> Void

    /// Whether this launch has swept what an earlier one left under the
    /// default root — see ``StagedFiles/sweep(_:keeping:)``.
    private static var sweptDefaultRoot = false

    /// - Parameter root: Where the downloads go. A suite passes one of its own,
    ///   which is never swept.
    init(
        source: @escaping @MainActor () -> (any CommonsPhotoSourcing)? = OpenHikesModel.makeHikeCommonsPhotoSource,
        root: URL? = nil,
        store: HikePhotoStore = .shared,
        save: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }
    ) {
        makeSource = source
        self.root = root ?? Self.defaultRoot
        self.store = store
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

    /// Whether `hike` is owed the question, along `route`, the line its screen
    /// read off the main actor.
    static func isOwed(_ hike: Hike, along route: [RouteCoordinate]) -> Bool {
        // In this order: a detached row's decoded columns trap — see
        // ``HikeDeletion``.
        hike.isAttached && !hike.isRecording && !hike.commonsPhotosAsked && route.count > 1 && hike.photos.isEmpty
    }

    /// Asks Commons for the photographs along `line` and copies each onto the
    /// hike as it lands, if the hike is owed the question, the switch is on,
    /// this launch may ask, and this opening has not asked about this line yet.
    /// A question about another line is withdrawn first, owed or not.
    ///
    /// - Parameter isOn: The hiker's switch, read before each photograph is
    ///   kept and watched while the question is out, so it has to read
    ///   `@Observable` state.
    /// - Returns: The question, for a suite to wait on, or `nil` when none was
    ///   asked.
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

    /// Withdraws the question out, if it was asked about a line other than the
    /// one at `revision`.
    func withdraw(unlessAbout revision: Int) {
        guard isSearching, askedRevision != revision else { return }
        stop()
    }

    /// Withdraws the question out, because the hiker turned the switch off. The
    /// hike is not written down as answered. This opening does not ask the
    /// withdrawn question again; one it never asked, it asks if the switch
    /// comes back on.
    func withdraw() {
        stop()
    }

    /// The hike's screens have left the sheet's stack: withdraws the question
    /// and asks nothing more. Called when ``SheetPresentation`` lets go of the
    /// hike's ``HikeDetailInteraction``, because a pop keeps that aside until
    /// the next change of path.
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
        private let save: @MainActor (ModelContext) throws -> Void
        /// The Commons pages dealt with so far, so a photograph the hiker
        /// deleted after it landed is not copied again from the answer.
        private var handled: Set<URL> = []

        init(
            hike: Hike,
            line: Line,
            isOn: @escaping @MainActor () -> Bool,
            store: HikePhotoStore,
            save: @escaping @MainActor (ModelContext) throws -> Void
        ) {
            self.hike = hike
            self.line = line
            self.isOn = isOn
            self.store = store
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
            // None found along the whole line is an answer too. Photographs
            // found are one only once one of them is on the hike.
            if found.isEmpty { markAsked() }
        }

        /// Whether what this question finds may still be kept.
        private var isCurrent: Bool { !Task.isCancelled && isOn() && line.holds() }

        /// Copies `photo` onto the hike, unless it was dealt with already, and
        /// counts Commons as having answered once it is on it.
        private func add(_ photo: CommonsPhoto) async {
            guard isCurrent, handled.insert(photo.credit.license.sourceURL).inserted else { return }
            let copied = await CommonsPhotoImport.add(
                photo,
                to: hike,
                // The pin was worked out from the line asked along, and an edit
                // can land while the file is written.
                pinStillHolds: { self.isCurrent },
                store: store,
                save: { try self.save($0) }
            )
            if copied { markAsked() }
        }

        /// Writes down that Commons has answered for the hike. A refused save
        /// puts it back, so the next opening asks again.
        private func markAsked() {
            guard isCurrent, hike.isAttached, !hike.commonsPhotosAsked, let context = hike.modelContext else { return }
            hike.commonsPhotosAsked = true
            do {
                try save(context)
            } catch {
                // Only this change: the shared context's other pending edits
                // are not this question's to throw away.
                hike.commonsPhotosAsked = false
                HikeCommonsPhotos.logger.error(
                    "A hike's Commons answer could not be saved: \(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }
}
