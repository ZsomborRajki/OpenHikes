//
//  HikeImportTests.swift
//  OpenHikesTests
//
//  What "imported" has to mean before anything acts on it: that the hike is in
//  a store opened fresh. The app's copy of the file is deleted on the strength
//  of it (``GPXInbox``), and an insert alone is only a change pending in a
//  context. So a save the store refused takes the row back out, says *storage*
//  rather than blaming the file, and leaves the copy alone.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Synchronization
import Testing

@Suite("Hike import")
struct HikeImportTests {
    /// The smallest file that is a route rather than a pin.
    private static let ridgeGPX = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
        <trk><name>Thumsee Loop</name><trkseg>
        <trkpt lat="47.6300" lon="12.8600"/>
        <trkpt lat="47.6310" lon="12.8600"/>
        <trkpt lat="47.6320" lon="12.8600"/>
        </trkseg></trk>
    </gpx>
    """

    /// The same line walked: twenty minutes, stamp to stamp.
    private static let timedGPX = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
        <trk><name>Thumsee Loop</name><trkseg>
        <trkpt lat="47.6300" lon="12.8600"><time>2026-06-01T08:00:00Z</time></trkpt>
        <trkpt lat="47.6310" lon="12.8600"><time>2026-06-01T08:10:00Z</time></trkpt>
        <trkpt lat="47.6320" lon="12.8600"><time>2026-06-01T08:20:00Z</time></trkpt>
        </trkseg></trk>
    </gpx>
    """

    /// One point: a pin, and the file the import's own policy refuses.
    private static let singlePointGPX = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
        <trk><trkseg><trkpt lat="47.6300" lon="12.8600"/></trkseg></trk>
    </gpx>
    """

    private func writeGPX(_ xml: String, in directory: URL) throws -> URL {
        let url = directory.appending(path: "route-\(UUID().uuidString).gpx")
        try Data(xml.utf8).write(to: url)
        return url
    }

    private func imported(_ url: URL, into context: ModelContext) async throws -> Hike {
        try #require(await HikeImport.hikes(from: url, into: context) { _, _ in [] }.hikes.first)
    }

    /// As an outcome rather than a throw, as `OpenHikesView` has it, so that
    /// what becomes of the copy can be asked of the result.
    private func outcome(
        importing url: URL,
        into context: ModelContext,
        save: @Sendable (ModelContext) throws -> Void = { try $0.save() }
    ) async -> HikeImportOutcome {
        do throws(HikeImportFailure) {
            let kept = try await HikeImport.hikes(from: url, into: context, choosing: { _, _ in [] }, save: save)
            return kept.hikes.isEmpty ? .canceled : .imported(kept.hikes)
        } catch {
            return .refused(error)
        }
    }

    /// On disk, because what is asked is what a relaunch would find.
    private func openStore(in sandbox: URL) throws -> ModelContext {
        ModelContext(try Scratch.container(in: sandbox))
    }

    private func refusal(_ outcome: HikeImportOutcome) -> HikeImportFailure? {
        guard case .refused(let failure) = outcome else { return nil }
        return failure
    }

    // MARK: What a reported success is worth

    @Test("a hike reported as imported is in a store opened fresh")
    func importedHikeSurvivesAReopen() async throws {
        let sandbox = try Scratch.folder()
        let file = try writeGPX(Self.ridgeGPX, in: sandbox)

        let id: UUID
        do {
            let context = try openStore(in: sandbox)
            // No `save()` here: it would pass the test on the import's behalf.
            id = try await imported(file, into: context).id
        }

        let reopened = try openStore(in: sandbox).fetch(
            FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })
        )
        #expect(reopened.count == 1)
        #expect(reopened.first?.route.count == 3)
    }

    @Test("a timed file's clock is kept on the row it was imported as")
    func timedFileKeepsItsClock() async throws {
        let sandbox = try Scratch.folder()
        let file = try writeGPX(Self.timedGPX, in: sandbox)

        let id: UUID
        do {
            let context = try openStore(in: sandbox)
            id = try await imported(file, into: context).id
        }

        #expect(try Fixture.hike(id, in: openStore(in: sandbox)).durationSeconds == 1200)
    }

    // MARK: Photo waypoints

    /// The waypoint is well off the track's line, so that a coordinate in the
    /// wrong place shows.
    private static let photographedGPX = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
        <wpt lat="47.7100" lon="12.9100">
        <time>2026-06-01T08:10:00Z</time>
        <name>Photo</name><sym>Photo</sym>
        </wpt>
        <trk><name>Thumsee Loop</name><trkseg>
        <trkpt lat="47.6300" lon="12.8600"/>
        <trkpt lat="47.6310" lon="12.8600"/>
        <trkpt lat="47.6320" lon="12.8600"/>
        </trkseg></trk>
    </gpx>
    """

    @Test("a photo waypoint becomes a place-only photo on the saved hike")
    func photoWaypointBecomesAPlaceOnlyPhoto() async throws {
        let sandbox = try Scratch.folder()
        let file = try writeGPX(Self.photographedGPX, in: sandbox)

        let id: UUID
        do {
            let context = try openStore(in: sandbox)
            id = try await imported(file, into: context).id
        }

        let hike = try Fixture.hike(id, in: openStore(in: sandbox))
        #expect(hike.photos.count == 1)
        let photo = try #require(hike.photos.first)
        #expect(photo.recordsPlaceOnly)
        #expect(photo.isAnchored)
        #expect(photo.latitude.map { $0.isApproximatelyEqual(to: 47.71, absoluteTolerance: 1e-9) } == true)
        #expect(photo.longitude.map { $0.isApproximatelyEqual(to: 12.91, absoluteTolerance: 1e-9) } == true)
    }

    @Test("a place-only photo has no file written for it")
    func photoWaypointWritesNoFile() async throws {
        let sandbox = try Scratch.folder()
        let file = try writeGPX(Self.photographedGPX, in: sandbox)
        let context = try openStore(in: sandbox)

        let hike = try await imported(file, into: context)

        let photo = try #require(hike.photos.first)
        let store = HikePhotoStore(storageRoot: sandbox)
        #expect(await offMain { !store.hasImage(for: photo) })
    }

    @Test("a file with no photo waypoints imports no photos")
    func plainFileImportsNoPhotos() async throws {
        let sandbox = try Scratch.folder()
        let file = try writeGPX(Self.ridgeGPX, in: sandbox)
        let context = try openStore(in: sandbox)

        let hike = try await imported(file, into: context)

        #expect(hike.photos.isEmpty)
    }

    // MARK: A store that says no

    @Test("a refused save is reported as a storage failure")
    func refusedSaveIsReportedAsAFailure() async throws {
        let sandbox = try Scratch.folder()
        let file = try writeGPX(Self.ridgeGPX, in: sandbox)
        let context = try Fixture.modelContext()

        // Discarded rather than returned: `#expect(throws:)` hands its
        // closure's result back as `sending`, and a `Hike` is main-actor
        // isolated.
        await #expect(throws: HikeImportFailure.notSaved) {
            _ = try await HikeImport.hikes(
                from: file,
                into: context,
                choosing: { _, _ in [] },
                save: { _ in throw CocoaError(.fileWriteUnknown) }
            )
        }
    }

    /// Left in the context, the row would land with whichever save next
    /// succeeds.
    @Test("a refused save leaves no hike behind to land later")
    func refusedSaveLeavesNothingInserted() async throws {
        let sandbox = try Scratch.folder()
        let file = try writeGPX(Self.ridgeGPX, in: sandbox)

        do {
            let context = try openStore(in: sandbox)
            _ = await outcome(importing: file, into: context) { _ in
                throw CocoaError(.fileWriteUnknown)
            }

            // The context a `@Query` draws from …
            let remaining = try context.fetch(FetchDescriptor<Hike>())
            #expect(remaining.isEmpty)
            // … and the save the app makes on every autosave tick, and again
            // when the scene leaves the foreground.
            try context.save()
        }

        let afterALaterSave = try openStore(in: sandbox).fetch(FetchDescriptor<Hike>())
        #expect(
            afterALaterSave.isEmpty,
            "a save the hiker was told failed must not land at the next one"
        )
    }

    /// Serializing an externally stored route takes hundreds of milliseconds
    /// for a few hundred thousand points, and lands while the document picker
    /// is still dismissing.
    @Test("the commit does not run on the main thread")
    func commitStaysOffTheMainThread() async throws {
        let sandbox = try Scratch.folder()
        let file = try writeGPX(Self.ridgeGPX, in: sandbox)
        let context = try openStore(in: sandbox)

        let sawMainThread = Mutex(true)
        let result = await outcome(importing: file, into: context) { writing in
            sawMainThread.withLock { $0 = Thread.isMainThread }
            try writing.save()
        }

        #expect(result.hike != nil)
        #expect(!sawMainThread.withLock { $0 })
    }

    @Test("a refused save says storage rather than blaming the file")
    func storageFailureDoesNotBlameTheFile() {
        #expect(
            HikeImportFailure.notSaved.errorDescription
                != HikeImportFailure.file(.unreadable).errorDescription
        )
        for failure in GPXImport.ImportFailure.allCases {
            #expect(
                HikeImportFailure.file(failure).errorDescription
                    == failure.errorDescription
            )
            #expect(
                HikeImportFailure.file(failure).recoverySuggestion
                    == failure.recoverySuggestion
            )
        }
    }

    // MARK: The copy the app owns

    @Test("a refused save keeps the inbox copy it was read from")
    func refusedSaveKeepsTheInboxCopy() async throws {
        let inbox = try makeInbox()
        defer { removeInbox(inbox) }
        let copied = try writeGPX(Self.ridgeGPX, in: inbox.directory)
        defer { try? FileManager.default.removeItem(at: copied) }
        let context = try Fixture.modelContext()

        let result = await outcome(importing: copied, into: context) { _ in
            throw CocoaError(.fileWriteUnknown)
        }

        #expect(refusal(result) == .notSaved)
        #expect(!result.discardsSourceCopy)
        // The screen's own rule: nothing else decides whether the copy goes.
        if result.discardsSourceCopy { await GPXInbox.discardCopy(at: copied) }
        #expect(
            FileManager.default.fileExists(atPath: copied.path),
            "the only copy of a hike that wasn't saved must survive the import"
        )
    }

    /// It would not become a hike on the next launch either.
    @Test("a file that can't be read takes its inbox copy with it")
    func unreadableFileDiscardsItsCopy() async throws {
        let inbox = try makeInbox()
        defer { removeInbox(inbox) }
        let copied = try writeGPX("not a GPX file at all", in: inbox.directory)
        defer { try? FileManager.default.removeItem(at: copied) }
        let context = try Fixture.modelContext()

        let result = await outcome(importing: copied, into: context)

        #expect(refusal(result) == .file(.unreadable))
        #expect(result.discardsSourceCopy)
        if result.discardsSourceCopy { await GPXInbox.discardCopy(at: copied) }
        #expect(!FileManager.default.fileExists(atPath: copied.path))
    }

    /// The parser hands such a track back, so it is the import that refuses it.
    @Test("a one-point file is refused as a file failure")
    func onePointFileIsTooShort() async throws {
        let sandbox = try Scratch.folder()
        let file = try writeGPX(Self.singlePointGPX, in: sandbox)
        let context = try Fixture.modelContext()

        let result = await outcome(importing: file, into: context)

        #expect(refusal(result) == .file(.tooShort))
        let remaining = try context.fetch(FetchDescriptor<Hike>())
        #expect(remaining.isEmpty)
    }

    /// The real `Documents/Inbox`: ``GPXInbox/discardCopy(at:)`` acts on nothing
    /// outside it, so a stand-in would pass for the wrong reason.
    private func makeInbox() throws -> (directory: URL, existed: Bool) {
        let inbox = try #require(GPXInbox.directory)
        let existed = FileManager.default.fileExists(atPath: inbox.path)
        try FileManager.default.createDirectory(
            at: inbox,
            withIntermediateDirectories: true
        )
        return (inbox, existed)
    }

    /// The host app's own inbox, if it had one, stays.
    private func removeInbox(_ inbox: (directory: URL, existed: Bool)) {
        guard !inbox.existed else { return }
        try? FileManager.default.removeItem(at: inbox.directory)
    }
}
