//
//  HikeRecorderTests+UnreadableJournal.swift
//  OpenHikesTests
//
//  A recording the phone's restart ended, on a launch that cannot read it. The
//  journal's files are there with their permissions taken away, which is what
//  a process gets before the first unlock: it can list them and delete them,
//  and not read them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension HikeRecorderTests {
    /// The walk on disk: its journal, and the owned draft with a photograph.
    struct InterruptedWalk {
        let sessionID: UUID
        let journal: TrackJournal
        let saved: TrackJournalSession
        let photos: PhotoStoreSandbox
    }

    /// Where the walk's three fixes and the widget's one after them are.
    private static let latitudes = (first: 47.63, resumed: 47.631, last: 47.632, widget: 47.633)
    private static let longitude = 12.86

    /// Three fixes with a pause between the first two, the last a minute old.
    func interruptedWalk() async throws -> InterruptedWalk {
        let sessionID = UUID()
        let journal = TrackJournal(directory: directory, clock: clock.read)
        try await journal.start(sessionID: sessionID, startedAt: clock.now)
        try await journal.append(point(latitude: Self.latitudes.first))
        clock.advance(by: 60)
        try await journal.pause(at: clock.now)
        clock.advance(by: 60)
        try await journal.resume(at: clock.now)
        clock.advance(by: 60)
        try await journal.append(point(latitude: Self.latitudes.resumed, flags: .resumed))
        clock.advance(by: 60)
        try await journal.append(point(latitude: Self.latitudes.last))
        try await journal.close()
        clock.advance(by: 60)

        let draft = Hike(title: "Interrupted Hike", distanceMeters: 0, id: sessionID, isRecording: true)
        context.insert(draft)
        draft.ownsRecordingDraft = true
        try context.save()
        let photos = PhotoStoreSandbox()
        _ = await HikePhotoImport.add(
            HikePhotoImportTests.sampleImageData(),
            to: draft,
            coordinate: nil,
            store: photos.store
        )
        try context.save()
        return InterruptedWalk(
            sessionID: sessionID,
            journal: journal,
            saved: try #require(try await journal.loadSession()),
            photos: photos
        )
    }

    private func point(latitude: Double, flags: RecordingPointFlags = []) -> RecordingPoint {
        RecordingPoint(
            latitude: latitude,
            longitude: Self.longitude,
            timestamp: clock.now,
            horizontalAccuracy: 8,
            flags: flags
        )
    }

    private func setReadable(_ readable: Bool, _ walk: InterruptedWalk) throws {
        for url in [walk.journal.journalURL, walk.journal.metadataURL] {
            try setPermissions(readable ? 0o600 : 0, at: url)
        }
    }

    func setPermissions(_ permissions: Int, at url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    /// Makes the journal one of another version, which no later read takes up.
    func setJournalVersion(_ version: UInt8, of journal: TrackJournal) throws {
        var bytes = try Data(contentsOf: journal.journalURL)
        bytes[4] = version
        try bytes.write(to: journal.journalURL)
    }

    /// Whether the walk is as the restart left it: both files, the draft and
    /// its photograph.
    private func expectUntouched(
        _ walk: InterruptedWalk,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        try setReadable(true, walk)
        let reread = try await TrackJournal(directory: directory, clock: clock.read).loadSession()
        #expect(reread?.points == walk.saved.points, sourceLocation: sourceLocation)
        #expect(reread?.metadata == walk.saved.metadata, sourceLocation: sourceLocation)
        let drafts = try ModelContext(container).fetch(FetchDescriptor<Hike>())
        #expect(drafts.map(\.id) == [walk.sessionID], sourceLocation: sourceLocation)
        #expect(drafts.first?.photos.count == 1, sourceLocation: sourceLocation)
        #expect(photoCount(walk) == 1, sourceLocation: sourceLocation)
    }

    func photoCount(_ walk: InterruptedWalk) -> Int {
        HikePhotoImportTests.fileCount(in: walk.photos.store.directory)
    }

    func widgetFix(for walk: InterruptedWalk) -> SharedRecordingFix {
        SharedRecordingFix(
            sessionID: walk.sessionID,
            latitude: Self.latitudes.widget,
            longitude: Self.longitude,
            timestamp: clock.now,
            horizontalAccuracy: 8
        )
    }

    private func intents(for recorder: HikeRecorder) -> HikeIntentCoordinator {
        HikeIntentCoordinator(
            recorder: recorder,
            container: container,
            calendar: Calendar(identifier: .gregorian),
            clock: clock.read
        )
    }

    // MARK: - Kept

    @Test("a Start after a launch that could not read the recording deletes nothing of it")
    func startKeepsAWalkThatCouldNotBeRead() async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let recorder = makeRecorder(photoStore: walk.photos.store)
        await recorder.recoverOpenSession()

        await recorder.start()
        await recorder.start()

        #expect(source.startCount == 0)
        #expect(recorder.phase == .unreadableJournal())
        #expect(recorder.isActive, "the map leads to its screen, and starts no walk beside it")
        #expect(recorder.currentHike?.id == walk.sessionID, "the draft's row and photographs are still its own")
        try await expectUntouched(walk)
    }

    enum Door: CaseIterable {
        case mapButton, recordingScreen, homeScreen, recordInstead
    }

    @Test("every way to a new recording opens the screen that explains the unreadable one", arguments: Door.allCases)
    func everyDoorOpensTheScreen(_ door: Door) async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let recorder = makeRecorder(automaticallyRecovers: true, photoStore: walk.photos.store)
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(
            recorder: recorder,
            walkSession: TrailWalkSession(context: context, clock: clock.read) { nil },
            openRequests: requests
        )
        if door != .homeScreen { await recorder.settleAutomaticRecovery() }

        switch door {
        case .mapButton: entry.requestRecording()
        case .recordingScreen: entry.requestRecording(fromRecordingScreen: true)
        case .homeScreen: entry.requestFromHomeScreen()
        case .recordInstead: entry.recordInsteadOfWalk()
        }
        await settleDelegateHop(until: "the screen to be asked for") { sent.received.count == 1 }

        #expect(sent.received.last == TrailWidgetDeepLink.recordingURL())
        #expect(recorder.hasScreenToShow)
        #expect(source.startCount == 0)
        try await expectUntouched(walk)
    }

    enum Command: CaseIterable {
        case start, toggle, pause, resume, stop, report
    }

    /// Siri and Shortcuts, Control Center, *Record Along a Trail*, the Live
    /// Activity's buttons and the watch's.
    @Test("an intent is told the recording cannot be read", arguments: Command.allCases)
    func intentsAreRefused(_ command: Command) async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let recorder = makeRecorder(automaticallyRecovers: true, photoStore: walk.photos.store)
        let intents = intents(for: recorder)

        await #expect(throws: HikeIntentFailure.recordingUnreadable) {
            switch command {
            case .start: _ = try await intents.startRecording()
            case .toggle: _ = try await intents.toggleHikeRecording(canPromptForLocation: true)
            case .pause: _ = try await intents.pauseRecording()
            case .resume: _ = try await intents.resumeRecording()
            case .stop: _ = try await intents.stopRecording()
            case .report: _ = try await intents.currentRecording()
            }
        }

        #expect(source.startCount == 0)
        try await expectUntouched(walk)
    }

    @Test("a recording that reads and cannot be written is taken up, and what is on disk stays as it was")
    func unwritableJournalIsTakenUp() async throws {
        let walk = try await interruptedWalk()
        let sharedStore = StubRecordingSharedStateStore()
        await sharedStore.setPendingFixes([widgetFix(for: walk)])
        let faults = JournalFaults()
        faults.refuseWrites()
        let recorder = makeRecorder(
            sharedStateStore: sharedStore,
            photoStore: walk.photos.store,
            openJournalHandle: faults.open
        )
        await recorder.recoverOpenSession()

        #expect(recorder.phase == .recording)
        #expect(recorder.stats.pointCount == walk.saved.points.count + 1)
        #expect(recorder.journalWriteFailure == .storageFull)
        #expect(await sharedStore.pendingFixes(for: walk.sessionID).count == 1)
        try await expectUntouched(walk)
    }

    enum SceneMove: CaseIterable {
        case toTheFront, awayFromIt
    }

    /// The session is known by then, and its figures are not.
    @Test(
        "the app coming to or leaving the front as a recording is read publishes no empty walk and writes nothing",
        arguments: SceneMove.allCases
    )
    func sceneMovesDuringARead(_ move: SceneMove) async throws {
        let walk = try await interruptedWalk()
        let sharedStore = StubRecordingSharedStateStore()
        await sharedStore.setPendingFixes([widgetFix(for: walk)])
        let gate = HeldJournalOpen()
        defer { gate.letThrough() }
        let faults = JournalFaults()
        faults.refuseWrites()
        let recorder = makeRecorder(
            sharedStateStore: sharedStore,
            photoStore: walk.photos.store,
            openJournalHandle: { url in
                try gate.open(url).close()
                return try faults.open(url)
            }
        )
        let recovering = Task { await recorder.recoverOpenSession() }
        await settleDelegateHop(until: "the recovery to open the journal") { gate.hasEntered }

        switch move {
        case .toTheFront: recorder.sceneDidBecomeActive()
        case .awayFromIt: recorder.sceneWillResignActive()
        }
        gate.letThrough()
        await recovering.value
        await recorder.sharedStateQueue.drain()

        #expect(recorder.phase == .recording)
        let published = await sharedStore.savedSnapshots()
        #expect(!published.isEmpty)
        #expect(published.allSatisfy { $0.pointCount == walk.saved.points.count + 1 })
        #expect(await sharedStore.pendingFixes(for: walk.sessionID).count == 1)
        try await expectUntouched(walk)
    }

    /// No later read helps this one, and only the hiker may end it.
    @Test("a recording in a version this build does not read is kept until it is discarded")
    func anotherVersionIsKept() async throws {
        let walk = try await interruptedWalk()
        try setJournalVersion(2, of: walk.journal)
        let fixes = try Data(contentsOf: walk.journal.journalURL)
        let metadata = try Data(contentsOf: walk.journal.metadataURL)
        let recorder = makeRecorder(photoStore: walk.photos.store)

        await recorder.recoverOpenSession()
        await recorder.start()

        #expect(recorder.phase == .unreadableJournal())
        #expect(source.startCount == 0)
        #expect(try Data(contentsOf: walk.journal.journalURL) == fixes)
        #expect(try Data(contentsOf: walk.journal.metadataURL) == metadata)
        #expect(photoCount(walk) == 1)

        await recorder.discard()
        #expect(recorder.phase == .idle)
        #expect(!FileManager.default.fileExists(atPath: walk.journal.journalURL.path))
    }

    /// `FileManager.fileExists` answers "no" here.
    @Test("a folder that cannot be looked into is not a missing recording")
    func unreadableFolderIsNotAMissingRecording() async throws {
        let walk = try await interruptedWalk()
        try setPermissions(0, at: directory)
        let recorder = makeRecorder(photoStore: walk.photos.store)

        await recorder.recoverOpenSession()

        try setPermissions(0o700, at: directory)
        #expect(recorder.phase == .unreadableJournal())
        try await expectUntouched(walk)
    }

    // MARK: - Read again

    enum Reader: CaseIterable {
        case appInFront, tryAgain, intent, report
    }

    @Test("a later read takes the recording up again with every point and pause", arguments: Reader.allCases)
    func laterReadTakesTheWalkUp(_ reader: Reader) async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let recorder = makeRecorder(photoStore: walk.photos.store)
        await recorder.recoverOpenSession()
        recorder.retryRecovery()
        await recorder.settleAutomaticRecovery()
        #expect(recorder.phase == .unreadableJournal(), "still not readable")
        try setReadable(true, walk)

        switch reader {
        case .appInFront: recorder.sceneDidBecomeActive()
        case .tryAgain: recorder.retryRecovery()
        case .intent:
            await #expect(throws: HikeIntentFailure.alreadyRecording) {
                try await self.intents(for: recorder).startRecording()
            }
        case .report:
            let report = try await intents(for: recorder).currentRecording()
            #expect(report.sessionID == walk.sessionID)
        }
        await recorder.settleAutomaticRecovery()

        #expect(recorder.phase == .recording)
        #expect(recorder.sessionID == walk.sessionID)
        #expect(recorder.currentHike?.id == walk.sessionID)
        #expect(recorder.stats.pointCount == walk.saved.points.count)
        let reread = try #require(try await recorder.journal?.loadSession())
        #expect(reread.points == walk.saved.points)
        #expect(reread.metadata.pausedIntervals == walk.saved.metadata.pausedIntervals)
        #expect(source.startCount == 1)
    }

    @Test("the watch's mirror reads nothing again")
    func mirrorReadsNothingAgain() async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let recorder = makeRecorder(photoStore: walk.photos.store)
        await recorder.recoverOpenSession()
        try setReadable(true, walk)

        await #expect(throws: HikeIntentFailure.recordingUnreadable) {
            try await self.intents(for: recorder).mirroredRecording()
        }

        #expect(recorder.phase == .unreadableJournal())
    }

    /// A launch before the first unlock can open neither the journal nor the
    /// saved hikes, and goes on without them after it.
    @Test("a launch on temporary storage takes the recording up once it reads, and its journal stays")
    func temporaryStorageTakesTheWalkUp() async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let recorder = makeRecorder(photoStore: walk.photos.store, storageIsDurable: false)
        await recorder.recoverOpenSession()
        try setReadable(true, walk)

        recorder.sceneDidBecomeActive()
        await recorder.settleAutomaticRecovery()

        #expect(recorder.phase == .recording)
        #expect(recorder.sessionID == walk.sessionID)
        #expect(recorder.stats.pointCount == walk.saved.points.count)
        try await expectUntouched(walk)
    }

    /// The panel would tick on for a recording nothing is writing to. The
    /// widget goes on taking its sparse fixes, which the later read merges.
    @Test("an unreadable recording takes its panel down and leaves the widget its fixes")
    func unreadableRecordingKeepsTheWidgetsFixes() async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let presenter = StubHikeActivityPresenter()
        presenter.simulatePreviousLaunch(.recording(sessionID: walk.sessionID))
        let defaults = Scratch.defaults()
        defaults.set(true, forKey: SettingsSwitch.liveActivities.key)
        let panel = HikeLiveActivityController(presenter: presenter, defaults: defaults, clock: clock.read)
        let sharedStore = StubRecordingSharedStateStore()
        await sharedStore.setPendingFixes([widgetFix(for: walk)])
        let recorder = makeRecorder(
            sharedStateStore: sharedStore,
            liveActivityController: panel,
            photoStore: walk.photos.store
        )

        await recorder.recoverOpenSession()
        await panel.settle()

        #expect(presenter.endUnownedKinds == [.recording])
        #expect(await sharedStore.clearCalls().isEmpty)

        try setReadable(true, walk)
        recorder.retryRecovery()
        await recorder.settleAutomaticRecovery()

        #expect(recorder.stats.pointCount == walk.saved.points.count + 1)
    }

    // MARK: - Discarded

    @Test("Discard Recording takes the unreadable recording, its draft and its photographs, and only once confirmed")
    func discardTakesTheDraftAndItsPhotographs() async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let sharedStore = StubRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: sharedStore, photoStore: walk.photos.store)
        await recorder.recoverOpenSession()
        let endings = EventFeed<ActivityEnding>()
        let sent = FeedReader(endings.events())
        let question = RecordingStopQuestion(recorder: recorder, endings: endings)

        question.confirmDiscard()
        #expect(question.isConfirmingDiscard)
        #expect(FileManager.default.fileExists(atPath: walk.journal.journalURL.path))
        await question.discard()

        #expect(recorder.phase == .idle)
        #expect(!FileManager.default.fileExists(atPath: walk.journal.journalURL.path))
        #expect(!FileManager.default.fileExists(atPath: walk.journal.metadataURL.path))
        #expect(try ModelContext(container).fetch(FetchDescriptor<Hike>()).isEmpty)
        #expect(await sharedStore.clearCalls() == [nil])
        await settleDelegateHop(until: "the draft's photograph to go") { self.photoCount(walk) == 0 }
        await settleDelegateHop(until: "the discard to be sent") { !sent.received.isEmpty }
        #expect(sent.received == [.recordingDiscarded(hikeID: walk.sessionID)])

        await recorder.start()
        #expect(source.startCount == 1)
    }

    @Test("a discard the disk refuses says so and keeps everything")
    func refusedDiscardKeepsTheWalk() async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let recorder = makeRecorder(photoStore: walk.photos.store)
        await recorder.recoverOpenSession()

        try setPermissions(0o500, at: directory)
        await recorder.discard()
        try setPermissions(0o700, at: directory)

        #expect(recorder.phase == .unreadableJournal(discardRefused: true))
        await recorder.start()
        #expect(source.startCount == 0)
        try await expectUntouched(walk)
    }

    @Test("a discard confirmed while the recording is being read again takes nothing")
    func discardDuringARereadTakesNothing() async throws {
        let walk = try await interruptedWalk()
        try setReadable(false, walk)
        let recorder = makeRecorder(photoStore: walk.photos.store)
        await recorder.recoverOpenSession()
        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed())
        question.confirmDiscard()
        try setReadable(true, walk)

        recorder.sceneDidBecomeActive()
        await question.discard()
        await recorder.settleAutomaticRecovery()

        #expect(recorder.phase == .recording)
        try await expectUntouched(walk)
    }
}
