//
//  HikeRecorderTests+JournalWrites.swift
//  OpenHikesTests
//
//  A recording whose journal cannot be written, for one write or for the rest
//  of the walk: it goes on, says so, and saves every fix once there is room.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

/// An App Group that takes no snapshot while its disk is full.
private actor FullDiskSharedStateStore: RecordingSharedStateStoring {
    var isFull = false
    private(set) var latest: SharedRecordingSnapshot?

    func setFull(_ isFull: Bool) { self.isFull = isFull }

    func save(_ snapshot: SharedRecordingSnapshot, reloadWidget: Bool) throws {
        if isFull { throw CocoaError(.fileWriteOutOfSpace) }
        latest = snapshot
    }

    func clear(sessionID: UUID?) { latest = nil }
    func pendingFixes(for sessionID: UUID) -> [SharedRecordingFix] { [] }
    func removePendingFixes(ids: Set<UUID>) { /* holds none */ }
}

extension HikeRecorderTests {
    private static let firstLatitude = 47.63
    private static let latitudeStep = 0.0004
    private static let longitude = 12.86

    /// Walks the fixes numbered `indices`, a minute apart.
    private func deliverFixes(_ indices: Range<Int>, to hikeRecorder: HikeRecorder) async {
        for index in indices {
            clock.advance(by: 60)
            source.deliver(fix(latitude: latitude(index)))
        }
        await hikeRecorder.journalQueue.drain()
    }

    private func latitude(_ index: Int) -> Double { Self.firstLatitude + Double(index) * Self.latitudeStep }

    /// A walk of two fixes that are on disk, and every write refused after.
    private func recorderOnAFullDisk(
        _ faults: JournalFaults,
        sharedStateStore: (any RecordingSharedStateStoring)? = nil,
        liveActivityController: HikeLiveActivityController? = nil
    ) async -> HikeRecorder {
        let hikeRecorder = makeRecorder(
            sharedStateStore: sharedStateStore,
            liveActivityController: liveActivityController,
            openJournalHandle: faults.open
        )
        await hikeRecorder.start()
        await deliverFixes(0..<2, to: hikeRecorder)
        faults.refuseWrites()
        return hikeRecorder
    }

    /// Fix `index`, taken by the widget a minute from now.
    private func widgetFix(_ index: Int, of sessionID: UUID) -> SharedRecordingFix {
        clock.advance(by: 60)
        return SharedRecordingFix(
            sessionID: sessionID,
            latitude: latitude(index),
            longitude: Self.longitude,
            timestamp: clock.now,
            horizontalAccuracy: 8
        )
    }

    private func expectRoute(
        of hike: Hike,
        through indices: some Sequence<Int>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(hike.route.map(\.latitude) == indices.map(latitude), sourceLocation: sourceLocation)
    }

    @Test("one failed write costs the walk nothing")
    func oneFailedWrite() async throws {
        let faults = JournalFaults()
        let hikeRecorder = makeRecorder(openJournalHandle: faults.open)
        await hikeRecorder.start()
        await deliverFixes(0..<2, to: hikeRecorder)

        faults.shortenNextWrite(keeping: TrackJournal.recordByteCount / 2)
        await deliverFixes(2..<5, to: hikeRecorder)

        #expect(hikeRecorder.phase == .recording)
        #expect(source.stopCount == 0)
        expectRoute(of: try await hikeRecorder.stop(), through: 0..<5)
    }

    /// Waits for the retry of a recorder whose retry has no delay.
    private func settleRetry(of hikeRecorder: HikeRecorder) async {
        await hikeRecorder.journalQueue.drain()
        await hikeRecorder.journalRetryTask?.value
        await hikeRecorder.journalQueue.drain()
    }

    @Test("a fix whose write failed is written with no other fix coming", arguments: [true, false])
    func failedFixIsTriedAgain(takenByTheWidget: Bool) async throws {
        let faults = JournalFaults()
        let store = StubRecordingSharedStateStore()
        let hikeRecorder = makeRecorder(
            sharedStateStore: store,
            openJournalHandle: faults.open,
            journalRetryDelay: .zero
        )
        await hikeRecorder.start()
        await deliverFixes(0..<2, to: hikeRecorder)
        await hikeRecorder.pendingFixMergeTask?.value
        let sessionID = try #require(hikeRecorder.sessionID)

        faults.shortenNextWrite(keeping: TrackJournal.recordByteCount / 2)
        if takenByTheWidget {
            await store.setPendingFixes([widgetFix(2, of: sessionID)])
            hikeRecorder.schedulePendingWidgetFixMerge()
        } else {
            await deliverFixes(2..<3, to: hikeRecorder)
        }
        await hikeRecorder.pendingFixMergeTask?.value
        await settleRetry(of: hikeRecorder)

        #expect(faults.takeShortWrite() == nil, "precondition: a write failed")
        #expect(hikeRecorder.storageNotice == nil)
        let onDisk = try #require(try await TrackJournal(directory: directory).loadSession())
        #expect(onDisk.points.map(\.latitude) == (0..<3).map(latitude))
    }

    @Test("a disk that stays full is asked once more for a fix, and not until it takes it")
    func fullDiskIsAskedOnceMore() async {
        let faults = JournalFaults()
        let hikeRecorder = makeRecorder(openJournalHandle: faults.open, journalRetryDelay: .zero)
        await hikeRecorder.start()
        await deliverFixes(0..<2, to: hikeRecorder)
        faults.refuseWrites()

        await deliverFixes(2..<3, to: hikeRecorder)
        await settleRetry(of: hikeRecorder)

        #expect(faults.refusedByteCounts.count == 2)
        #expect(hikeRecorder.journalRetryTask == nil)
        #expect(hikeRecorder.storageNotice != nil)
    }

    @Test("a disk that is full until Stop loses no fix, and Stop fails until there is room")
    func fullUntilStop() async throws {
        let faults = JournalFaults()
        let hikeRecorder = await recorderOnAFullDisk(faults)
        await deliverFixes(2..<6, to: hikeRecorder)
        #expect(hikeRecorder.phase == .recording)
        #expect(hikeRecorder.stats.pointCount == 6)

        await #expect(throws: RecordingFailure.self) { _ = try await hikeRecorder.stop() }
        guard case .failed(.storage) = hikeRecorder.phase else {
            Issue.record("the hiker is told the walk is not saved, not \(hikeRecorder.phase)")
            return
        }
        hikeRecorder.dismissFailure()
        #expect(hikeRecorder.phase == .paused)
        #expect(hikeRecorder.storageNotice != nil)

        faults.refuseWrites(nil)
        expectRoute(of: try await hikeRecorder.stop(), through: 0..<6)
        #expect(hikeRecorder.phase == .idle)
        #expect(hikeRecorder.storageNotice == nil)
    }

    @Test("a pause whose write fails is a pause, and the walk after it is recorded")
    func pauseOnAFullDisk() async throws {
        let faults = JournalFaults()
        let hikeRecorder = await recorderOnAFullDisk(faults)
        await deliverFixes(2..<3, to: hikeRecorder)

        let pausedAt = clock.now
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        #expect(hikeRecorder.phase == .paused)
        #expect(source.stopCount == 1, "the feed is parked as for any pause")

        clock.advance(by: 600)
        let resumedAt = clock.now
        await hikeRecorder.resume()
        await deliverFixes(3..<5, to: hikeRecorder)
        #expect(hikeRecorder.phase == .recording)

        faults.refuseWrites(nil)
        await deliverFixes(5..<6, to: hikeRecorder)
        let onDisk = try #require(try await TrackJournal(directory: directory).loadSession())
        #expect(onDisk.points.map(\.latitude) == (0..<6).map(latitude))
        #expect(onDisk.points.map { $0.flags.contains(.resumed) } == [false, false, false, true, false, false])
        #expect(onDisk.metadata.pausedIntervals == [RecordingPauseInterval(startedAt: pausedAt, endedAt: resumedAt)])
        expectRoute(of: try await hikeRecorder.stop(), through: 0..<6)
    }

    @Test("a pause the app makes on a full disk is counted from where the stop began")
    func autoPauseOnAFullDisk() async throws {
        let faults = JournalFaults()
        let hikeRecorder = makeRecorder(openJournalHandle: faults.open, autoPause: true)
        await hikeRecorder.start()
        faults.refuseWrites()
        walk(from: 0, fixes: 5)
        stay(at: 40, for: AutoPausePolicy.standard.minimumStopSeconds)
        await settleAutoPause(hikeRecorder)
        #expect(hikeRecorder.isAutoPaused)
        #expect(hikeRecorder.stats.pointCount == 5, "the stop's first minutes are given back")

        walk(from: 60, fixes: 4)
        await settleAutoPause(hikeRecorder)
        #expect(hikeRecorder.phase == .recording)
        let pointCount = hikeRecorder.stats.pointCount
        faults.refuseWrites(nil)
        let hike = try await hikeRecorder.stop()

        #expect(pointCount > 5)
        #expect(hike.route.count == pointCount)
    }

    @Test("the widget keeps its fixes until they are written, and they are saved once")
    func widgetMergeOnAFullDisk() async throws {
        let faults = JournalFaults()
        let store = StubRecordingSharedStateStore()
        let hikeRecorder = await recorderOnAFullDisk(faults, sharedStateStore: store)
        await hikeRecorder.pendingFixMergeTask?.value
        let sessionID = try #require(hikeRecorder.sessionID)
        await store.setPendingFixes([widgetFix(2, of: sessionID)])

        try await hikeRecorder.mergePendingWidgetFixes(for: sessionID)
        try await hikeRecorder.mergePendingWidgetFixes(for: sessionID)
        #expect(hikeRecorder.phase == .recording)
        #expect(hikeRecorder.stats.pointCount == 3)
        #expect(await store.pendingFixes(for: sessionID).count == 1)

        await deliverFixes(3..<4, to: hikeRecorder)
        faults.refuseWrites(nil)
        try await hikeRecorder.mergePendingWidgetFixes(for: sessionID)

        #expect(await store.pendingFixes(for: sessionID).isEmpty)
        expectRoute(of: try await hikeRecorder.stop(), through: 0..<4)
    }

    /// The merge fails, and the read behind it does not: the journal is closed,
    /// as after a Stop that could not read the walk back, and does not open.
    @Test("a recording whose widget fixes cannot be merged is not called empty")
    func unmergedFixesAreAskedAbout() async throws {
        let faults = JournalFaults()
        let store = StubRecordingSharedStateStore()
        let hikeRecorder = makeRecorder(sharedStateStore: store, openJournalHandle: faults.open)
        await hikeRecorder.start()
        await deliverFixes(0..<1, to: hikeRecorder)
        await hikeRecorder.pendingFixMergeTask?.value
        let sessionID = try #require(hikeRecorder.sessionID)
        await store.setPendingFixes([widgetFix(1, of: sessionID)])
        try await hikeRecorder.journal?.close()
        faults.failOpens(1)

        #expect(await hikeRecorder.settledStopStep() == .couldNotRead)
        #expect(await hikeRecorder.settledStopStep() == .askName, "merged, they make a line")
    }

    @Test("a Stop that cannot merge the widget's fixes saves no walk without them")
    func stopWaitsForTheWidgetsFixes() async throws {
        let faults = JournalFaults()
        let store = StubRecordingSharedStateStore()
        let hikeRecorder = makeRecorder(sharedStateStore: store, openJournalHandle: faults.open)
        await hikeRecorder.start()
        await deliverFixes(0..<2, to: hikeRecorder)
        await hikeRecorder.pendingFixMergeTask?.value
        let sessionID = try #require(hikeRecorder.sessionID)
        await store.setPendingFixes([widgetFix(2, of: sessionID)])
        try await hikeRecorder.journal?.close()
        faults.failOpens(1)

        await #expect(throws: RecordingFailure.self) { _ = try await hikeRecorder.stop() }
        #expect(await store.pendingFixes(for: sessionID).count == 1)
        hikeRecorder.dismissFailure()

        expectRoute(of: try await hikeRecorder.stop(), through: 0..<3)
    }

    @Test("the widget is told of a resume it missed once the journal is written again")
    func widgetIsToldAgain() async {
        let faults = JournalFaults()
        let store = FullDiskSharedStateStore()
        let hikeRecorder = makeRecorder(sharedStateStore: store, openJournalHandle: faults.open)
        await hikeRecorder.start()
        await deliverFixes(0..<2, to: hikeRecorder)
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        await hikeRecorder.sharedStateQueue.drain()
        #expect(await store.latest?.isCapturingFixes == false)

        faults.refuseWrites()
        await store.setFull(true)
        await hikeRecorder.resume()
        await deliverFixes(2..<3, to: hikeRecorder)
        await hikeRecorder.sharedStateQueue.drain()
        #expect(await store.latest?.isCapturingFixes == false)

        faults.refuseWrites(nil)
        await store.setFull(false)
        await deliverFixes(3..<4, to: hikeRecorder)
        await hikeRecorder.sharedStateQueue.drain()
        #expect(await store.latest?.isCapturingFixes == true)
    }

    @Test("the notice is there while a write is owed, and changes with nothing else")
    func noticeFollowsTheWrites() async {
        let faults = JournalFaults()
        let hikeRecorder = await recorderOnAFullDisk(faults)
        #expect(hikeRecorder.storageNotice == nil)
        let changes = ObservationCounter { _ = hikeRecorder.storageNotice }

        await deliverFixes(2..<7, to: hikeRecorder)
        await changes.settle()
        let full = hikeRecorder.storageNotice
        #expect(full?.contains("storage is full") == true)
        #expect(changes.count == 1, "no fix redraws the notice")

        faults.refuseWrites(.fileWriteUnknown)
        await deliverFixes(7..<8, to: hikeRecorder)
        #expect(hikeRecorder.storageNotice != nil)
        #expect(hikeRecorder.storageNotice != full, "only a full disk is called full")

        faults.refuseWrites(nil)
        await deliverFixes(8..<9, to: hikeRecorder)
        #expect(hikeRecorder.storageNotice == nil)
    }

    @Test("a paused walk is written as the app leaves the front or comes back to it", arguments: [true, false])
    func pausedWalkIsWritten(asTheAppLeaves: Bool) async throws {
        let faults = JournalFaults()
        let hikeRecorder = await recorderOnAFullDisk(faults)
        await deliverFixes(2..<3, to: hikeRecorder)
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        #expect(hikeRecorder.storageNotice != nil)

        faults.refuseWrites(nil)
        if asTheAppLeaves { hikeRecorder.sceneWillResignActive() } else { hikeRecorder.sceneDidBecomeActive() }
        await hikeRecorder.journalQueue.drain()

        #expect(hikeRecorder.storageNotice == nil)
        let onDisk = try #require(try await TrackJournal(directory: directory).loadSession())
        #expect(onDisk.points.count == 3)
        #expect(onDisk.metadata.pausedIntervals.count == 1)
    }

    @Test("the widget and the Lock Screen go on showing a running recording")
    func surfacesGoOnRecording() async throws {
        let faults = JournalFaults()
        let store = StubRecordingSharedStateStore()
        let presenter = StubHikeActivityPresenter()
        let defaults = Scratch.defaults()
        defaults.set(true, forKey: SettingsSwitch.liveActivities.key)
        let panel = HikeLiveActivityController(presenter: presenter, defaults: defaults, clock: clock.read)
        let hikeRecorder = await recorderOnAFullDisk(faults, sharedStateStore: store, liveActivityController: panel)

        await deliverFixes(2..<22, to: hikeRecorder)
        await panel.settle()
        await hikeRecorder.sharedStateQueue.drain()

        let snapshot = try #require(await store.savedSnapshots().last)
        #expect(snapshot.isCapturingFixes)
        #expect(snapshot.pointCount > 2)
        #expect(presenter.startedSubjects.count == 1)
        #expect(presenter.endCount == 0)
    }
}
