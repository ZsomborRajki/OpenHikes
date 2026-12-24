//
//  TemporaryStorageRecordingTests.swift
//  OpenHikesTests
//
//  A recording on a launch that could not open the saved hikes, and what the
//  launch after it finds. Every launch here is a recorder of its own over the
//  one journal folder: on the saved hikes, or on a store of its own that goes
//  with it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

@Suite("Recording when the saved hikes could not be opened")
final class TemporaryStorageRecordingTests {
    enum Launch: CaseIterable {
        case savedHikes, temporaryStorage
    }

    /// How a finished walk comes to be in the hands of such a launch.
    enum Origin: CaseIterable {
        case begunThere, takenUpRunning, takenUpPaused, alreadyEnded
    }

    static let name = "Ridge at Dawn"
    static let offered = "Schönau to Ridge Path"
    private static let latitudes = [47.63, 47.631, 47.632]
    private static let longitude = 12.86

    let saved: ModelContainer
    let source = StubRecordingLocationSource()
    let clock = TestClock()
    let workouts = StubWorkoutWriter()
    let photos = PhotoStoreSandbox()
    private let directory: URL
    private let defaults = Scratch.defaults()
    /// One for every launch, because the recorder keeps its container alive
    /// and nothing else keeps the recorder.
    private var launches: [HikeRecorder] = []

    init() throws {
        saved = try Fixture.modelContainer()
        directory = try Scratch.folder()
        defaults.set(false, forKey: SettingsSwitch.autoPause.key)
        defaults.set(true, forKey: SettingsSwitch.saveHikesToHealth.key)
    }

    var journalIsThere: Bool {
        FileManager.default.fileExists(atPath: TrackJournal(directory: directory, clock: clock.read).journalURL.path)
    }

    /// The app opened again, once it has looked for a recording.
    func open(
        on launch: Launch,
        sharedStateStore: (any RecordingSharedStateStoring)? = nil
    ) async throws -> HikeRecorder {
        let recorder = HikeRecorder(
            container: launch == .savedHikes ? saved : try Fixture.modelContainer(),
            photoStore: photos.store,
            source: source,
            defaults: defaults,
            powerMonitor: PowerStateMonitor(read: { PowerState() }, observesNotifications: false),
            sharedStateStore: sharedStateStore,
            workoutWriter: workouts,
            journalDirectory: directory,
            storageIsDurable: launch == .savedHikes,
            clock: clock.read,
            journalFlushDelay: .zero,
            automaticallyRecovers: false
        )
        launches.append(recorder)
        await recorder.recoverOpenSession()
        return recorder
    }

    func hikes(of recorder: HikeRecorder) throws -> [Hike] {
        try recorder.container.mainContext.fetch(FetchDescriptor<Hike>())
    }

    private func savedHikes() throws -> [Hike] {
        try ModelContext(saved).fetch(FetchDescriptor<Hike>())
    }

    func walkOn(_ recorder: HikeRecorder, latitudes: [Double]) {
        for latitude in latitudes {
            clock.advance(by: 60)
            source.deliver(
                CLLocation(
                    coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: Self.longitude),
                    altitude: 600,
                    horizontalAccuracy: 8,
                    verticalAccuracy: 5,
                    course: 0,
                    speed: 1,
                    timestamp: clock.now
                )
            )
        }
    }

    /// A walk an earlier launch left in the journal, with its draft and the
    /// draft's photograph and place in the saved hikes. Returns its id.
    @discardableResult func interruptedWalk(
        latitudes: [Double] = latitudes,
        paused: Bool = false,
        ended: Bool = false
    ) async throws -> UUID {
        let sessionID = UUID()
        let journal = TrackJournal(directory: directory, clock: clock.read)
        try await journal.start(sessionID: sessionID, startedAt: clock.now)
        for latitude in latitudes {
            clock.advance(by: 60)
            try await journal.append(
                RecordingPoint(
                    latitude: latitude,
                    longitude: Self.longitude,
                    timestamp: clock.now,
                    horizontalAccuracy: 8
                )
            )
        }
        clock.advance(by: 60)
        if paused { try await journal.pause(at: clock.now) }
        if ended {
            try await journal.finish(at: clock.now, customName: Self.name, offeredTitle: Self.offered)
        } else {
            try await journal.close()
        }

        let context = saved.mainContext
        let draft = Hike(title: "Morning Hike", distanceMeters: 0, id: sessionID, isRecording: true)
        context.insert(draft)
        draft.ownsRecordingDraft = true
        try context.save()
        try HikePlaceChange.add(
            TrailPlace(latitude: 47.631, longitude: Self.longitude, symbol: .viewpoint),
            to: draft,
            in: context
        )
        await photos.add(capturedAt: [clock.now], to: draft)
        try context.save()
        return sessionID
    }

    /// A launch on temporary storage that has just finished a walk.
    func finishedWalk(_ origin: Origin) async throws -> (recorder: HikeRecorder, id: UUID) {
        switch origin {
        case .begunThere: break
        case .takenUpRunning: try await interruptedWalk()
        case .takenUpPaused: try await interruptedWalk(paused: true)
        case .alreadyEnded: try await interruptedWalk(ended: true)
        }
        let recorder = try await open(on: .temporaryStorage)
        if origin == .begunThere {
            await recorder.start()
            walkOn(recorder, latitudes: Self.latitudes)
        }
        if origin != .alreadyEnded {
            try await recorder.stop(customName: Self.name, offeredTitle: Self.offered)
        }
        return (recorder, try #require(try hikes(of: recorder).first).id)
    }

    // MARK: - Finished

    @Test("a walk finished there is listed, and the next launch saves it for good, once", arguments: Origin.allCases)
    func nextLaunchSavesTheWalk(_ origin: Origin) async throws {
        let (there, id) = try await finishedWalk(origin)
        let shown = try hikes(of: there)
        #expect(there.phase == .idle)
        #expect(shown.map(\.customName) == [Self.name])
        #expect(shown.first?.isRecording == false)
        #expect(journalIsThere)
        #expect(workouts.written.isEmpty)
        let line = try #require(shown.first).route

        // Quit and reopened with nothing better, and then with the hikes.
        let again = try await open(on: .temporaryStorage)
        #expect(try hikes(of: again).map(\.id) == [id])
        #expect(journalIsThere)
        _ = try await open(on: .savedHikes)

        let hike = try #require(try savedHikes().first)
        #expect(try savedHikes().count == 1)
        #expect(hike.id == id)
        #expect(!hike.isRecording)
        #expect(hike.route == line)
        #expect(hike.customName == Self.name)
        #expect(hike.title == Self.offered)
        #expect(hike.walks?.count == 1)
        #expect(hike.photos.count == (origin == .begunThere ? 0 : 1))
        #expect(hike.places.count == (origin == .begunThere ? 0 : 1))
        #expect(!journalIsThere)
        await settleDelegateHop(until: "the workout to be written") { !self.workouts.written.isEmpty }

        _ = try await open(on: .savedHikes)
        #expect(try savedHikes().count == 1)
        #expect(try savedHikes().first?.walks?.count == 1)
        #expect(workouts.written.map(\.hikeID) == [id])
    }

    @Test("a walk the app ended in the middle of there is taken up by the next launch, with its draft")
    func appEndedInTheMiddle() async throws {
        let id = try await interruptedWalk()
        let there = try await open(on: .temporaryStorage)
        #expect(there.phase == .recording)
        walkOn(there, latitudes: [47.633, 47.634])
        await there.journalQueue.drain()

        let next = try await open(on: .savedHikes)

        #expect(next.phase == .recording)
        #expect(next.sessionID == id)
        #expect(next.stats.pointCount == Self.latitudes.count + 2)
        #expect(next.currentHike?.photos.count == 1)
        #expect(next.currentHike?.places.count == 1)
    }

    /// The queue is cleared at Stop, on such a launch as on any other.
    @Test("the widget's waiting fix goes into the walk both launches save")
    func widgetFixIsKept() async throws {
        let id = try await interruptedWalk()
        let shared = StubRecordingSharedStateStore()
        clock.advance(by: 60)
        await shared.setPendingFixes([
            SharedRecordingFix(
                sessionID: id,
                latitude: 47.633,
                longitude: Self.longitude,
                timestamp: clock.now,
                horizontalAccuracy: 8
            ),
        ])
        let there = try await open(on: .temporaryStorage, sharedStateStore: shared)
        try await there.stop()
        #expect(await shared.pendingFixes(for: id).isEmpty)

        _ = try await open(on: .savedHikes, sharedStateStore: shared)

        #expect(try savedHikes().first?.route.count == Self.latitudes.count + 1)
    }

    /// The journal outlived its save by a moment, and the app ended in it.
    @Test("a walk that was saved before is not saved again, nor its workout written again")
    func savedWalkStaysAsItIs() async throws {
        let id = try await interruptedWalk(ended: true)
        let draft = try #require(try saved.mainContext.fetch(FetchDescriptor<Hike>()).first)
        draft.isRecording = false
        draft.customName = "Renamed Since"
        try saved.mainContext.save()

        _ = try await open(on: .temporaryStorage)
        #expect(journalIsThere)
        _ = try await open(on: .savedHikes)

        #expect(try savedHikes().map(\.id) == [id])
        #expect(try savedHikes().first?.customName == "Renamed Since")
        #expect(!journalIsThere)
        #expect(workouts.written.isEmpty)
    }

    // MARK: - Thrown away

    @Test("a recording discarded there is gone, and the next launch clears its draft and photographs")
    func discardTakesTheWalk() async throws {
        try await interruptedWalk()
        let there = try await open(on: .temporaryStorage)
        await there.discard()
        #expect(!journalIsThere)

        let next = try await open(on: .savedHikes)

        #expect(next.phase == .idle)
        #expect(try savedHikes().isEmpty)
        await settleDelegateHop(until: "the draft's photograph to go") {
            HikePhotoImportTests.fileCount(in: self.photos.store.directory) == 0
        }
    }

    @Test("a discard question left up from the recording takes nothing of the finished walk")
    func lateDiscardTakesNothing() async throws {
        let (there, id) = try await finishedWalk(.takenUpRunning)

        await there.discard()

        #expect(journalIsThere)
        #expect(try hikes(of: there).map(\.id) == [id])
    }

    @Test("a finished walk deleted there does not come back, and makes room for a recording")
    func deletedWalkStaysDeleted() async throws {
        let (there, id) = try await finishedWalk(.takenUpRunning)
        try HikeDeletion.delete(try hikes(of: there), store: photos.store, workouts: workouts)
        await there.discardKeptWalk(ofDeletedHike: UUID())
        #expect(journalIsThere, "another hike's deletion")

        await there.discardKeptWalk(ofDeletedHike: id)
        #expect(!journalIsThere)
        _ = try await open(on: .savedHikes)
        #expect(try savedHikes().isEmpty)

        let starts = source.startCount
        await there.start()
        #expect(source.startCount == starts + 1)
    }

    /// The saved hike has the copy's id, and Health finds a workout by it.
    @Test("deleting the copy of a saved walk there asks Health for nothing")
    func deletingTheCopyLeavesTheWorkout() async throws {
        let (there, _) = try await finishedWalk(.alreadyEnded)
        // Once a workout is written, a copy that had one would be marked.
        _ = try await open(on: .savedHikes)
        await settleDelegateHop(until: "the saved walk's workout to be written") { !self.workouts.written.isEmpty }
        try HikeDeletion.delete(try hikes(of: there), store: photos.store, workouts: workouts)

        // Asked for the next one, so that it would have been asked for that.
        let context = there.container.mainContext
        let exported = Fixture.hike(in: context)
        let exportedID = exported.id
        try HikeLocalState.forHike(exportedID, in: context).wroteToHealth = true
        try context.save()
        try HikeDeletion.delete([exported], store: photos.store, workouts: workouts)
        await settleDelegateHop(until: "Health to be asked for the next workout") {
            self.workouts.deleted.contains(exportedID)
        }
        #expect(workouts.deleted == [exportedID])
    }

    // MARK: - Stop with no line

    /// Its draft, and what is on it, are in the store that did not open.
    @Test("Stop asks before it ends a recording taken up there with no line")
    func stopAsksAboutARecordingTakenUp() async throws {
        try await interruptedWalk(latitudes: [47.63])
        let there = try await open(on: .temporaryStorage)
        #expect(await there.settledStopStep() == .confirmDiscard)

        await there.discard()
        await there.start()
        walkOn(there, latitudes: [47.63])
        #expect(await there.settledStopStep() == .endEmpty, "one begun there has all of its own there")
    }
}
