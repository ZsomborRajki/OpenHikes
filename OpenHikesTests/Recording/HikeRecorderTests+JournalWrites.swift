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

extension HikeRecorderTests {
    private static let firstLatitude = 47.63
    private static let latitudeStep = 0.0004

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
        await store.setPendingFixes([
            SharedRecordingFix(
                sessionID: sessionID,
                latitude: latitude(2),
                longitude: 12.86,
                timestamp: clock.now.addingTimeInterval(60),
                horizontalAccuracy: 8
            ),
        ])

        await hikeRecorder.mergePendingWidgetFixes(for: sessionID)
        await hikeRecorder.mergePendingWidgetFixes(for: sessionID)
        #expect(hikeRecorder.phase == .recording)
        #expect(hikeRecorder.stats.pointCount == 3)
        #expect(await store.pendingFixes(for: sessionID).count == 1)

        clock.advance(by: 60)
        await deliverFixes(3..<4, to: hikeRecorder)
        faults.refuseWrites(nil)
        await hikeRecorder.mergePendingWidgetFixes(for: sessionID)

        #expect(await store.pendingFixes(for: sessionID).isEmpty)
        expectRoute(of: try await hikeRecorder.stop(), through: 0..<4)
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

    @Test("a paused walk is written once the app comes back to the front")
    func comingBackWritesAPausedWalk() async throws {
        let faults = JournalFaults()
        let hikeRecorder = await recorderOnAFullDisk(faults)
        await deliverFixes(2..<3, to: hikeRecorder)
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        #expect(hikeRecorder.storageNotice != nil)

        faults.refuseWrites(nil)
        hikeRecorder.sceneDidBecomeActive()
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
