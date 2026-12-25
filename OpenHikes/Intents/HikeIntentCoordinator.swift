//
//  HikeIntentCoordinator.swift
//  OpenHikes
//
//  Everything an App Intent can do, with none of AppIntents in it: a suite
//  hands this class a stub-sourced recorder and reads the answers, which an
//  intent's own `perform()` returns in an opaque result.
//
//  It keeps no state of its own. The recorder is the one authority on whether a
//  hike is being recorded. Whatever reads its phase settles the launch's
//  recovery first (``HikeRecorder/settleAutomaticRecovery()``), and reads the
//  phase again after acting, because the recorder reports a refusal as
//  `.failed` and does not throw it.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

@MainActor
final class HikeIntentCoordinator {
    private let recorder: HikeRecorder
    private let container: ModelContainer
    private let calendar: Calendar
    private let clock: @Sendable () -> Date
    /// The trail being walked, or `nil`: the walk session's answer, asked each
    /// time a recording is about to start. See
    /// ``TrailWalkSession/walkBesideNewRecording()``.
    private let walkUnderWay: @MainActor () -> String?
    /// How the library is read. A suite hands in a read that fails, or one that
    /// notes which thread it ran on.
    private let libraryReads: LibraryTotalsSweep.Reads
    /// `false` for a launch on the in-memory fallback, whose store holds none of
    /// the saved hikes and reads without an error: its library is unread, not
    /// empty, and a hike missing from it is not gone.
    private let storageIsDurable: Bool
    /// How a hike is opened in the view tree. The root view reads the model's
    /// alone, so the coordinator that intents act through is handed those.
    private let openRequests: HikeOpenRequests

    /// Where a store failure's own words go. They are a developer's, and every
    /// ``HikeIntentFailure`` is read aloud by Siri.
    private static let logger = Logger(subsystem: "OpenHikes", category: "Intents")

    init(
        recorder: HikeRecorder,
        container: ModelContainer,
        calendar: Calendar = .autoupdatingCurrent,
        clock: @escaping @Sendable () -> Date = { Date() },
        walkUnderWay: @escaping @MainActor () -> String? = { nil },
        libraryReads: LibraryTotalsSweep.Reads = .store,
        storageIsDurable: Bool = true,
        openRequests: HikeOpenRequests = HikeOpenRequests()
    ) {
        self.recorder = recorder
        self.container = container
        self.calendar = calendar
        self.clock = clock
        self.walkUnderWay = walkUnderWay
        self.libraryReads = libraryReads
        self.storageIsDurable = storageIsDurable
        self.openRequests = openRequests
    }
}

// MARK: - Controlling a recording

extension HikeIntentCoordinator {
    /// Whether a recording started or resumed right now would meet a prompt of
    /// Core Location's, which only the foreground can show.
    var locationNeedsForeground: Bool {
        switch recorder.source.authorization {
        // Reduced accuracy meets a second prompt, on a start and a resume both.
        case .authorized: !recorder.source.hasFullAccuracy
        // Nothing on screen undoes a refusal, so bringing the app forward would
        // interrupt for nothing.
        case .denied: false
        case .notDetermined: true
        }
    }

    /// Whether a Start has to go on in the app, where location's prompts can be
    /// shown. One that a kept walk stands in the way of is refused first, so that
    /// nobody is asked to open the app for it.
    func startNeedsForeground() async throws(HikeIntentFailure) -> Bool {
        await settleRecorder()
        try throwIfWalkIsKept()
        return locationNeedsForeground
    }

    /// See ``HikeRecorder/refusesStartOverKeptWalk()``.
    private func throwIfWalkIsKept() throws(HikeIntentFailure) {
        guard recorder.keptForNextLaunch == nil else { throw .recording(.lastRecordingUnsaved) }
    }

    /// Switched over the phase and not gated on `isActive`, which is true for a
    /// failed session too. No default, so that a new phase fails to compile here
    /// and is not reported as a success.
    func startRecording() async throws(HikeIntentFailure) -> LiveRecordingReport {
        await settleRecorder()
        switch recorder.phase {
        // `start()` resets a failed session and tries again, so a refusal the hiker
        // has since put right starts cleanly.
        case .idle, .failed: break
        // Another Start, still waiting on the hiker's answer to a location prompt.
        // Nothing is recording yet, so this one is told what it waits on.
        case .waitingForFix where recorder.isAwaitingStartAnswer && locationNeedsForeground:
            throw .needsLocationPermission
        case .waitingForFix, .recording, .paused: throw .alreadyRecording
        case .saving, .recovering: throw .busyFinishing
        case .unreadableJournal: throw .recordingUnreadable
        }
        // Ahead of the walk, which the hiker would end for nothing.
        try throwIfWalkIsKept()
        // After the phase, so that a recording already running is reported as that.
        // A walk is not ended from here, because Siri and Control Center cannot ask
        // the hiker whether they mean to.
        if let trail = walkUnderWay() { throw .walking(trail: trail) }
        await startWithdrawingOnCancellation()
        // An install that has never been asked gets the system's prompt, and has no
        // recording until the hiker answers. Waited for, as long as the prompt is
        // up, so that what is reported is the answer and never the question.
        await recorder.settleStart()
        try await withdrawUnansweredStart()
        try throwIfRecorderFailed()
        // Ended before it had a session, by a Stop from another surface while the
        // prompt was up.
        guard recorder.sessionID != nil else { throw .noActiveRecording }
        // `start()` does not reset a failed session that kept its id, and returns
        // having done nothing.
        guard recorder.isCapturingFixes else { throw .busyFinishing }
        return liveReport()
    }

    /// `recorder.start()`, with the Start withdrawn if the intent is cancelled
    /// while it waits.
    ///
    /// The precision sheet is met inside `start()`, waits as long as the hiker
    /// leaves it up, and hears of no cancellation, so the cancellation is answered
    /// here. The handler runs wherever `cancel()` was called, so it hops to the
    /// main actor. It reads the Start and begins the discard with no suspension
    /// between, as ``withdrawUnansweredStart()`` does, so only one of the two ends
    /// it.
    private func startWithdrawingOnCancellation() async {
        await withTaskCancellationHandler {
            await recorder.start()
        } onCancel: { [recorder] in
            Task { @MainActor in
                guard recorder.isAwaitingStartAnswer else { return }
                await recorder.discard()
            }
        }
    }

    /// Withdraws the Start when the intent was cancelled before it had a session,
    /// by the hiker or by the system giving up on it.
    ///
    /// Left standing, an Allow tapped afterwards would start a recording that
    /// nobody was told of. The prompt, still up, is then only a question about
    /// permission.
    private func withdrawUnansweredStart() async throws(HikeIntentFailure) {
        guard Task.isCancelled, recorder.sessionID == nil else { return }
        if recorder.isAwaitingStartAnswer { await recorder.discard() }
        try throwIfRecorderFailed()
        throw .needsLocationPermission
    }

    func pauseRecording() async throws(HikeIntentFailure) -> LiveRecordingReport {
        await settleRecorder()
        guard !recorder.isJournalUnreadable else { throw .recordingUnreadable }
        // A Start still waiting on the hiker has nothing to pause: the session the
        // Allow makes would run under a Pause reported as done. The refusal names
        // the wait, because the watch and the Live Activity show that Start as a
        // recording. Granted and without a session is only the journal being
        // opened.
        if recorder.isAwaitingStartAnswer {
            throw locationNeedsForeground ? .needsLocationPermission : .noActiveRecording
        }
        // The hiker can take over a pause the app made. It is then no longer ended
        // for them (`HikeRecorder+AutoPause.swift`).
        guard recorder.phase == .waitingForFix || recorder.phase == .recording || recorder.isAutoPaused else {
            throw .noActiveRecording
        }
        recorder.pause()
        try throwIfRecorderFailed()
        // Read back, because `pause()` refuses a recording with no session, and one
        // a Stop is ending, and both still read as taking fixes.
        guard recorder.phase == .paused else { throw .noActiveRecording }
        return liveReport()
    }

    /// A walk whose resume was refused is still paused, and its panel keeps its
    /// Resume up. Asked again, it is tried again, and Core Location with it
    /// (``HikeRecorder/reopenRefusedResume()``).
    func resumeRecording() async throws(HikeIntentFailure) -> LiveRecordingReport {
        await settleRecorder()
        guard !recorder.isJournalUnreadable else { throw .recordingUnreadable }
        recorder.reopenRefusedResume()
        guard recorder.phase == .paused else { throw .notPaused }
        let session = recorder.sessionID
        await recorder.resume()
        try throwIfRecorderFailed()
        // A Resume that a Stop, a Discard or another walk overtook returns having
        // done nothing, with no failure to read.
        guard recorder.sessionID == session, recorder.isCapturingFixes else {
            throw unresumedRefusal()
        }
        return liveReport()
    }

    /// Why a Resume that did not fail left the walk it asked about not
    /// recording.
    private func unresumedRefusal() -> HikeIntentFailure {
        switch recorder.phase {
        // Saved or thrown away; or still paused, with a Discard under way or
        // another Resume waiting on the precision prompt.
        case .idle, .paused: .noActiveRecording
        case .saving, .recovering: .busyFinishing
        // Another walk, started after this one ended.
        case .waitingForFix, .recording: .alreadyRecording
        case .unreadableJournal: .recordingUnreadable
        case .failed(let failure): .recording(failure)
        }
    }

    /// Stops the recording as the recording screen's Stop does, and reports what
    /// that came to.
    ///
    /// Its first question is that button's, ``HikeRecorder/settledStopStep()``. A
    /// walk with a line is saved. A recording with nothing in it ends, leaving no
    /// draft. One with no line that holds photographs or places is left as it
    /// was, because only the screen can ask whether they go with it. Going
    /// straight to the save would fail the last two and leave them running. One
    /// that cannot be read is left as it was too.
    ///
    /// A stretch trail matching could not decide does not hold the save up:
    /// *Edit Route* asks about it later (``RouteAssembly``). A walk whose resume
    /// was refused is stopped as the paused walk it still is.
    func stopRecording() async throws(HikeIntentFailure) -> StoppedRecordingReport {
        await settleRecorder()
        recorder.reopenRefusedResume()
        try throwUnlessStoppable()
        // Acted on with no suspension between, as the button does: every wait is
        // inside the step, and `discard()` stops the sensors before its own first
        // one.
        switch await recorder.settledStopStep() {
        case .askName: return .saved(try await saveStoppedRecording())
        case .endEmpty: return try await endEmptyRecording()
        case .confirmDiscard: throw .recordingNeedsDiscardChoice
        case .couldNotRead: throw .couldNotReadRecording
        case nil:
            // The recording ended while its fixes were counted, or another Stop is
            // counting them now.
            try throwUnlessStoppable()
            throw .busyFinishing
        }
    }

    /// Refuses every phase that ``HikeRecorder/isStoppable`` does not offer Stop
    /// in, each with its own sentence.
    private func throwUnlessStoppable() throws(HikeIntentFailure) {
        switch recorder.phase {
        case .waitingForFix, .recording, .paused: return
        case .idle: throw .noActiveRecording
        case .saving, .recovering: throw .busyFinishing
        case .unreadableJournal: throw .recordingUnreadable
        case .failed(let failure): throw .recording(failure)
        }
    }

    private func saveStoppedRecording() async throws(HikeIntentFailure) -> SharedHikeSummary {
        do {
            return SharedHikeSummary(try await recorder.stop())
        } catch let failure as RecordingFailure {
            throw .recording(failure)
        } catch {
            // Its own case and not `.storage`, which is about a read: this was a write.
            Self.logger.error(
                "Stopping a recording for an intent failed: \(error.localizedDescription, privacy: .public)"
            )
            throw .couldNotSave
        }
    }

    /// Ends a recording with no line and nothing on it, leaving no draft. The
    /// phase is read back, because a discard the recorder could not finish is
    /// reported as `.failed`.
    private func endEmptyRecording() async throws(HikeIntentFailure) -> StoppedRecordingReport {
        await recorder.discard()
        try throwIfRecorderFailed()
        return .endedEmpty
    }

    /// The recording as it stands. One still waiting for its first fix counts,
    /// because the hiker has started it. A failed one is reported as the failure:
    /// its distance is no longer being added to.
    func currentRecording() async throws(HikeIntentFailure) -> LiveRecordingReport {
        await settleRecorder()
        return try reportedRecording()
    }

    /// ``currentRecording()`` for the watch's mirror. It asks every few seconds,
    /// so a recording that cannot be read is not read again for it.
    func mirroredRecording() async throws(HikeIntentFailure) -> LiveRecordingReport {
        await recorder.settleAutomaticRecovery()
        return try reportedRecording()
    }

    private func reportedRecording() throws(HikeIntentFailure) -> LiveRecordingReport {
        switch recorder.phase {
        case .waitingForFix, .recording, .paused: return liveReport()
        case .unreadableJournal: throw .recordingUnreadable
        case .failed(let failure): throw .recording(failure)
        case .idle, .saving, .recovering: throw .noActiveRecording
        }
    }

    private func liveReport() -> LiveRecordingReport {
        LiveRecordingReport(
            distance: Measurement(
                value: recorder.stats.distanceMeters,
                unit: .meters
            ),
            elapsed: recorder.elapsedSeconds(),
            isPaused: recorder.phase == .paused,
            trailName: recorder.stats.currentTrail?.name,
            // The recording screen dims the trail's name for the same reason, and this
            // is read by someone who cannot see the screen.
            isTrailNameStale: recorder.stats.isCurrentTrailStale,
            sessionID: recorder.sessionID
        )
    }

    /// Whether the recording `report` is of goes on. Another one under way is not
    /// it, nor is one being saved or discarded, whose session the recorder holds
    /// until it has cleaned up.
    func isUnderWay(_ report: LiveRecordingReport) -> Bool {
        report.sessionID != nil && report.sessionID == recorder.sessionID
            && recorder.isStoppable && !recorder.isDiscarding
    }

    /// Waits out a recovery pass before ``HikeRecorder/phase`` is read.
    ///
    /// A launch that recovers automatically is in `.recovering` from the moment
    /// the recorder is made, with something to recover or not, and the system can
    /// launch the app only to run an intent. Unsettled, that intent would answer
    /// about the launch: "still finishing your last recording" to a hiker who has
    /// none.
    ///
    /// A recording the last read could not take up is read again first, because a
    /// process the system launched before the phone was unlocked stays up, and
    /// nothing else asks until the app is opened.
    func settleRecorder() async {
        recorder.retryRecovery()
        await recorder.settleAutomaticRecovery()
    }

    /// Throws the recorder's own `.failed` phase. An intent that only awaited
    /// `start()` would report a hike that never began.
    private func throwIfRecorderFailed() throws(HikeIntentFailure) {
        guard case .failed(let failure) = recorder.phase else { return }
        throw .recording(failure)
    }
}

extension HikeIntentCoordinator: HikeRecordingControlHandling {
    /// Reads the recorder when it runs and not the control's drawn state, which
    /// can be older than the last change. Settled first, because a tap in Control
    /// Center may be what launched the process.
    func toggleHikeRecording(
        canPromptForLocation: Bool
    ) async throws -> HikeRecordingControlOutcome {
        await settleRecorder()
        switch recorder.phase {
        case .idle, .failed:
            try throwIfWalkIsKept()
            // Both prompts, the location one and the precise one, can only be shown in
            // front. Skipped once the intent has brought the app forward.
            guard canPromptForLocation || !locationNeedsForeground else {
                return .requiresForegroundAuthorization
            }
            _ = try await startRecording()
        case .waitingForFix, .recording, .paused:
            _ = try await stopRecording()
        case .saving, .recovering:
            throw HikeIntentFailure.busyFinishing
        case .unreadableJournal:
            throw HikeIntentFailure.recordingUnreadable
        }
        return .completed
    }
}

// MARK: - Opening a hike

extension HikeIntentCoordinator {
    /// Asks for a hike to be opened, as though its widget had been tapped.
    /// Nothing is checked here, because that path ignores a hike deleted since.
    func openHike(withID id: UUID) {
        openRequests.open(hikeID: id)
    }

    /// Starts a recording, and then asks for the trail it follows to be opened.
    ///
    /// In that order, because the start can be refused, and takes the map's
    /// selection for the recording.
    ///
    /// - Returns: no trail where another device deleted it while location's
    ///   prompt was up. The recording goes on without it.
    func startRecording(
        alongTrailWithID id: UUID
    ) async throws(HikeIntentFailure) -> (recording: LiveRecordingReport, trail: SharedHikeSummary?) {
        let recording = try await startRecording()
        let trail = try? finishedHike(withID: id)
        if let trail {
            // Kept for a view, it is let go of once that recording has ended:
            // whoever opens the app then is not following it.
            openRequests.open(hikeID: trail.id, keptWhile: { self.isUnderWay(recording) })
        }
        return (recording, trail)
    }
}

// MARK: - Reading what has been walked

extension HikeIntentCoordinator {
    /// The outing that started last of those *Totals* counts: a clocked hike, or
    /// one walk along a saved trail.
    ///
    /// Not the newest `Hike` row: a trail drawn or saved today has not been walked,
    /// and a walk today along an old trail is dated by the trail. An outing whose
    /// stamps lie ahead of now is passed over until it has begun, and a recording
    /// still going is left out by the sweep. A hike asked about by name is
    /// ``finishedHike(withID:)``'s.
    ///
    /// The day, the length and the time are the outing's and not the row's, so
    /// this is never a row of the catalogue.
    func lastOuting() async throws(HikeIntentFailure) -> SharedHikeSummary {
        let library = try await readLibrary()
        let trails = Dictionary(
            library.hikes.map { ($0.hikeID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // A walk whose trail has not synced down yet has no name to be reported by,
        // and is passed over.
        let latest = library.outings
            .compactMap { outing in trails[outing.hikeID].map { (outing: outing, trail: $0) } }
            .max { $0.outing.date < $1.outing.date }
        guard let latest else {
            // A library of plans is not an empty one.
            throw library.hikes.isEmpty ? .noHikesYet : .nothingWalkedYet
        }
        return Self.summary(of: latest.outing, along: latest.trail)
    }

    /// The outings *Totals* counts that began today, by the hiker's calendar and
    /// by now.
    ///
    /// Read from the whole library and not from the day's rows: a walk today can
    /// overlap a recording begun yesterday, and the overlap is what keeps it from
    /// counting twice (``LibraryTotals``).
    func totalsForToday() async throws(HikeIntentFailure) -> HikeTotalsReport {
        let today = clock()
        let outings = try await readLibrary().outings.filter { calendar.isDate($0.date, inSameDayAs: today) }
        return HikeTotalsReport(
            hikeCount: outings.count,
            distance: Measurement(
                value: outings.reduce(0) { $0 + $1.distanceMeters },
                unit: .meters
            )
        )
    }

    /// Every hike, and the outings walked by now, read and counted off the main
    /// actor by ``LibraryTotalsSweep``.
    private func readLibrary() async throws(HikeIntentFailure) -> (
        hikes: [LibraryHikeFacts], outings: [LibraryOuting]
    ) {
        guard storageIsDurable else { throw .storage }
        do {
            return try await LibraryTotalsSweep.outings(from: container, asOf: clock(), using: libraryReads)
        } catch {
            throw Self.storageFailure(error)
        }
    }

    /// What a failed read of the store is refused with. The error is logged and
    /// not carried.
    private static func storageFailure(_ error: any Error) -> HikeIntentFailure {
        logger.error("Reading hikes for an intent failed: \(error.localizedDescription, privacy: .public)")
        return .storage
    }

    /// Every finished hike, newest first, for Spotlight, the App Group's
    /// catalogue and the watch, which all take it for the whole library.
    ///
    /// Read off the main actor, because the launch asks while the map is coming
    /// up.
    func finishedHikes() async throws(HikeIntentFailure) -> [SharedHikeSummary] {
        guard storageIsDurable else { throw .storage }
        do {
            return try await Self.readFinishedHikes(from: container, using: libraryReads)
        } catch {
            throw Self.storageFailure(error)
        }
    }

    /// The finished ones of every hike `reads` returns, newest first.
    ///
    /// The rows come through ``LibraryTotalsSweep/Reads`` so that a suite sees
    /// where the read ran, so they are filtered and sorted here and not by a
    /// predicate.
    @concurrent
    nonisolated private static func readFinishedHikes(
        from container: ModelContainer,
        using reads: LibraryTotalsSweep.Reads
    ) async throws -> [SharedHikeSummary] {
        assertOffMainThread("Reading the whole library must stay off the main thread")
        return try reads.hikes(ModelContext(container))
            .filter { !$0.isRecording }
            .map { SharedHikeSummary($0) }
            .sorted { $0.date > $1.date }
    }

    /// One named hike, or the failure that says it is gone, or, where the store
    /// could not be opened, that the hikes could not be read. An identifier can
    /// outlive its hike, in a shortcut or a Spotlight result.
    func finishedHike(withID id: UUID) throws(HikeIntentFailure) -> SharedHikeSummary {
        // Drafts are left out by the fetch, not after it: nothing keeps two rows of
        // the mirrored store from having one identifier.
        var finished = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id && !$0.isRecording })
        finished.fetchLimit = 1
        let found: SharedHikeSummary?
        do {
            // A context for each question: a long-lived one would go on serving
            // hikes deleted since.
            found = try ModelContext(container).fetch(finished).first.map { SharedHikeSummary($0) }
        } catch {
            throw Self.storageFailure(error)
        }
        guard let found else { throw storageIsDurable ? .hikeNotFound : .storage }
        return found
    }

    /// An outing by the figures *Totals* sums for it, dated by when it began: a
    /// clocked hike's first stamp, not the date its file gave the row.
    ///
    /// Its time is the one its own screen shows. A clocked hike's is first stamp
    /// to last, as its row has it. A walk's is its active time, never the clock of
    /// the recording or file its trail came from.
    private static func summary(
        of outing: LibraryOuting,
        along trail: LibraryHikeFacts
    ) -> SharedHikeSummary {
        let seconds = outing.isWalk ? outing.movingSeconds : trail.clock?.duration
        return SharedHikeSummary(
            id: trail.hikeID,
            name: trail.title,
            date: outing.date,
            distanceMeters: outing.distanceMeters,
            durationSeconds: seconds.flatMap { $0 > 0 ? $0 : nil }
        )
    }
}

// MARK: - The panel's own buttons

/// The Live Activity's half of ``HikeRecordingControlHandling``. A Lock Screen
/// tap cannot go on in the foreground and ask Core Location, as a Control Center
/// tap can: this never throws, and has the panel say a refusal
/// (``HikeActivityControlRefusal``).
extension HikeIntentCoordinator {
    func performHikeActivityControl(_ action: HikeActivityControlAction) async {
        do {
            switch action {
            case .pause: _ = try await pauseRecording()
            case .resume: _ = try await resumeRecording()
            }
        } catch {
            // The controller decides whether it is cheap enough to push now.
            recorder.liveActivityController?.noteControlRefusal(Self.refusal(for: error))
        }
    }

    /// The failure, in the words the panel has room for. A resume without precise
    /// location is the one worth its own: nothing can prompt for it here.
    private static func refusal(for failure: HikeIntentFailure) -> HikeActivityControlRefusal {
        switch failure {
        case .recording(.preciseLocationRequired): .needsPreciseLocation
        case .noActiveRecording, .notPaused, .alreadyRecording: .notRecording
        default: .failed
        }
    }
}
