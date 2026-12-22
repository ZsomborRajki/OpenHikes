//
//  HikeIntentCoordinator.swift
//  OpenHikes
//
//  The whole of what an App Intent can do, with none of AppIntents in it.
//
//  Every intent in this folder is a title, a phrase and one call into here.
//  That split is the point: `AppIntent.perform()` can only be exercised by the
//  system, whereas this class takes the same `HikeRecorder` and
//  `ModelContainer` the app runs on and can be handed a stub-sourced recorder
//  by a suite — which is how the start/pause/resume/stop paths are tested with
//  no ActivityKit, no Core Location and no App Group behind them.
//
//  It deliberately owns no state of its own. The recorder is the single
//  authority on whether a hike is being recorded — the widget, the Live
//  Activity and the recording screen all read it — and a second answer kept
//  here would be a fourth surface able to disagree with the other three.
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
    /// The trail being walked, or `nil` — the walk session's answer, asked
    /// rather than kept for the reason the recorder is: one authority each.
    private let walkUnderWay: @MainActor () -> String?
    /// How the library is read, for what has been walked and for the finished
    /// hikes the launch sweep publishes. The app only ever reads the store; a
    /// suite hands in a failing read, because a `ModelContext` cannot be made
    /// to throw on demand, or one that notes which thread it ran on.
    private let libraryReads: LibraryTotalsSweep.Reads
    /// `false` for a launch on the in-memory fallback, whose store holds none
    /// of the saved hikes: one missing from it is unread, not gone.
    private let storageIsDurable: Bool

    /// Where a store failure's own words go. They are logged rather than
    /// spoken: the underlying text is a SwiftData message written for a
    /// developer, and ``HikeIntentFailure/storage`` is read aloud by Siri.
    private static let logger = Logger(subsystem: "OpenHikes", category: "Intents")

    init(
        recorder: HikeRecorder,
        container: ModelContainer,
        calendar: Calendar = .autoupdatingCurrent,
        clock: @escaping @Sendable () -> Date = { Date() },
        walkUnderWay: @escaping @MainActor () -> String? = { nil },
        libraryReads: LibraryTotalsSweep.Reads = .store,
        storageIsDurable: Bool = true
    ) {
        self.recorder = recorder
        self.container = container
        self.calendar = calendar
        self.clock = clock
        self.walkUnderWay = walkUnderWay
        self.libraryReads = libraryReads
        self.storageIsDurable = storageIsDurable
    }
}

// MARK: - Controlling a recording

extension HikeIntentCoordinator {
    /// What Core Location will do to a recording started right now.
    ///
    /// Read by the intents *before* starting rather than inferred from a
    /// failure afterwards: `HikeRecorder.start()` answers `.notDetermined` by
    /// putting up the system prompt and returning, which from a background
    /// intent is a recording that silently never begins.
    ///
    /// Reduced accuracy is reported separately from `.granted` because it is
    /// the *second* prompt location can put up and the recorder walks into it
    /// on both paths that matter: `activateSessionIfPossible()` and `resume()`
    /// each call `requestTemporaryFullAccuracy()` and then fail with
    /// `.preciseLocationRequired` when it did not land. That request cannot
    /// show its alert from the background either, so treating a
    /// reduced-accuracy hiker as authorized turns "start a hike" into "turn
    /// on Precise Location in Settings" for somebody whose phone is in their
    /// pocket.
    var authorization: HikeIntentAuthorization {
        switch recorder.source.authorization {
        case .authorized: recorder.source.hasFullAccuracy ? .granted : .reducedAccuracy
        case .denied: .denied
        case .notDetermined: .undecided
        }
    }

    /// Switched over exhaustively rather than gated on `isActive`, which is
    /// true for a *failed* session as well — that is how the recording screen
    /// offers the hiker their way back to one. It is not a hike underway, and
    /// answering "already recording" to it would be the wrong sentence about
    /// the wrong problem. Exhaustive so that a phase
    /// added later fails to compile here rather than falling into a default
    /// that quietly reports success.
    ///
    /// - Parameter canPromptForLocation: whether a location prompt the start
    ///   would meet can be answered where this runs. `false` from the watch:
    ///   the prompt is the phone's, and a phone in a pocket cannot show it, so
    ///   the start would wait on an answer nobody can give. It is refused
    ///   with why instead, as Control Center's toggle defers to the app for
    ///   the same reason.
    func startRecording(
        canPromptForLocation: Bool = true
    ) async throws(HikeIntentFailure) -> LiveRecordingReport {
        await settleRecorder()
        switch recorder.phase {
        // `start()` resets a failed session and tries again, so a refusal the
        // hiker has since fixed — permission granted in Settings — starts
        // cleanly on the second ask.
        case .idle, .failed: break
        // Another Start, still waiting on the hiker's answer to a location
        // prompt. What it comes to is not known yet, and "already recording"
        // said over the prompt is the sentence #1655 took away from the first
        // Start; this one is told what the recording waits on.
        case .waitingForFix where recorder.isAwaitingStartAnswer && authorization.needsForeground:
            throw .needsLocationPermission
        case .waitingForFix, .recording, .paused: throw .alreadyRecording
        case .saving, .recovering: throw .busyFinishing
        }
        // After the phase, so a recording already running is reported as
        // that. A walk is not ended from here: Siri and the watch cannot ask
        // the hiker whether they mean to, and the map's button can.
        if let trail = walkUnderWay() { throw .walking(trail: trail) }
        // After both, so what stands in the way first is named first.
        guard canPromptForLocation || !authorization.needsForeground else { throw .needsLocationPermission }
        await startWithdrawingOnCancellation()
        // `start()` answers an install that has never asked by putting up the
        // system's prompt and returning, and no recording exists until the
        // hiker answers it. Waited for, so what is reported is the answer — a
        // session, or the refusal — and never the question: Siri said
        // "Recording your hike" over a prompt the hiker then declined. It
        // waits for as long as the prompt is up, as a Start already allowed
        // waits inside `start()` on the precision sheet.
        await recorder.settleStart()
        try await withdrawUnansweredStart()
        try throwIfRecorderFailed()
        // Ended before it had a session, by a Stop from Siri, the watch or
        // Control Center while the prompt was up: nothing is recording, and
        // nothing is being finished either.
        guard recorder.sessionID != nil else { throw .noActiveRecording }
        // A failed session that kept its id is not reset by `start()`, which
        // then returns having done nothing. Without this the hiker is told
        // their hike is being recorded by the very call that declined to.
        guard recorder.isCapturingFixes else { throw .busyFinishing }
        return liveReport()
    }

    /// `recorder.start()`, with the Start withdrawn if the intent is cancelled
    /// while it waits.
    ///
    /// A grant at approximate location is met inside `start()` by the
    /// precision sheet, which waits for as long as the hiker leaves it up and
    /// which no cancellation reaches. So the cancellation is answered where it
    /// lands: the Start is ended as ``withdrawUnansweredStart()`` ends one at
    /// the prompt, and the activation, let go of before the sheet is
    /// answered, makes no session from the answer (#967). The handler runs
    /// wherever `cancel()` was called, so the withdrawal hops to the main
    /// actor. It reads the Start and begins the Discard with no suspension
    /// in between, as ``withdrawUnansweredStart()`` does, so however the two
    /// race only one of them ends it.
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

    /// Withdraws the Start when the intent was cancelled before it had a
    /// session: by the hiker, or by the system giving up on it.
    /// ``HikeRecorder/settleStart()`` stops waiting on the prompt then, and a
    /// cancellation inside `start()` has already set the withdrawal going —
    /// see ``startWithdrawingOnCancellation()``.
    ///
    /// Left standing, an Allow tapped afterwards would start a recording
    /// behind a request that had already ended, and nobody would have been
    /// told it began. It is ended as a Stop ends a Start that has no session,
    /// and the prompt, still up, is then only a question about permission.
    private func withdrawUnansweredStart() async throws(HikeIntentFailure) {
        guard Task.isCancelled, recorder.sessionID == nil else { return }
        if recorder.isAwaitingStartAnswer { await recorder.discard() }
        try throwIfRecorderFailed()
        throw .needsLocationPermission
    }

    func pauseRecording() async throws(HikeIntentFailure) -> LiveRecordingReport {
        await settleRecorder()
        // A Start still waiting on the hiker's answer has nothing to pause
        // yet: the session the Allow makes would run under a Pause the hiker
        // had been told landed (#1683). It is told what the recording waits
        // on, as a second Start is: the watch and the Live Activity still
        // show that Start as the recording it is about to be, and "isn't
        // recording" said beside it contradicts the screen it was tapped on.
        // Granted and still without a session is only the journal being
        // opened, a moment with nothing to wait on the hiker for.
        if recorder.isAwaitingStartAnswer {
            throw authorization.needsForeground ? .needsLocationPermission : .noActiveRecording
        }
        // A pause the app made is one the hiker can still ask for: it becomes
        // theirs, and is no longer ended for them (`HikeRecorder+AutoPause.swift`).
        guard recorder.phase == .waitingForFix || recorder.phase == .recording || recorder.isAutoPaused else {
            throw .noActiveRecording
        }
        recorder.pause()
        try throwIfRecorderFailed()
        // Read back rather than assumed, as a Resume's is: `pause()` refuses
        // a recording with no session to mark the Pause in, and one a Stop is
        // ending, which both still read as taking fixes. A Pause it refused
        // is not reported as one that landed.
        guard recorder.phase == .paused else { throw .noActiveRecording }
        return liveReport()
    }

    /// A walk whose resume was refused is still paused, so asked again it is
    /// tried again, and Core Location asked again — see
    /// ``HikeRecorder/reopenRefusedResume()``. The Lock Screen's panel keeps
    /// its Resume up after a refusal, and a second tap told that the hike was
    /// no longer recording took down the only words saying how to put it right.
    func resumeRecording() async throws(HikeIntentFailure) -> LiveRecordingReport {
        await settleRecorder()
        recorder.reopenRefusedResume()
        guard recorder.phase == .paused else { throw .notPaused }
        let session = recorder.sessionID
        await recorder.resume()
        try throwIfRecorderFailed()
        // A Resume that a Stop, a Discard or another walk overtook returns
        // having done nothing, and leaves no failure to read (#1608). Only
        // the walk asked about taking fixes again is a resumed one.
        guard recorder.sessionID == session, recorder.isCapturingFixes else {
            throw unresumedRefusal()
        }
        return liveReport()
    }

    /// Why a Resume that did not fail left the walk it asked about not
    /// recording, read off where the recorder is now. Exhaustive for the
    /// reason ``startRecording()`` is.
    private func unresumedRefusal() -> HikeIntentFailure {
        switch recorder.phase {
        // Saved or thrown away, or still paused: a Discard is under way, or
        // another Resume is waiting on the precision prompt.
        case .idle, .paused: .noActiveRecording
        case .saving, .recovering: .busyFinishing
        // Another walk, started after this one ended.
        case .waitingForFix, .recording: .alreadyRecording
        case .failed(let failure): .recording(failure)
        }
    }

    /// Stops the recording as the recording screen's Stop button does, and
    /// reports what that came to (#1535).
    ///
    /// The button's first question is ``HikeRecorder/settledStopStep()``, and
    /// so is this. Going straight to the save failed a recording with no line
    /// as too short and left its draft running, where only the screen could
    /// end it. Now a recording with nothing in it ends, as the button ends it.
    /// One holding photographs or places is left as it was, because only the
    /// screen can ask whether they go with it. A walk with a line is saved.
    ///
    /// A stretch trail matching could not decide no longer holds the save up:
    /// the hike is written with the measurement there and the question kept
    /// on it, for *Edit Route* to ask — see ``RouteAssembly``. A choice
    /// between two lines on a map has no voice answer, and now needs none.
    ///
    /// A walk whose resume was refused is stopped as the paused walk it still
    /// is, as the panel's Stop stops it — see
    /// ``HikeRecorder/reopenRefusedResume()``.
    func stopRecording() async throws(HikeIntentFailure) -> StoppedRecordingReport {
        await settleRecorder()
        recorder.reopenRefusedResume()
        try throwUnlessStoppable()
        // Acted on without a suspension in between, as the button acts on it:
        // the wait for the walk's last fixes is inside the step, and
        // `discard()` stops the sensors before its own first one.
        switch await recorder.settledStopStep() {
        case .askName: return .saved(try await saveStoppedRecording())
        case .endEmpty: return try await endEmptyRecording()
        case .confirmDiscard: throw .recordingNeedsDiscardChoice
        case nil:
            // The recording ended while its fixes were counted, or another
            // Stop is counting them now and will end it.
            try throwUnlessStoppable()
            throw .busyFinishing
        }
    }

    /// The phases Stop is offered in, as ``HikeRecorder/isStoppable``, with
    /// the refusal for every other one. Exhaustive for the reason
    /// ``startRecording()`` is.
    private func throwUnlessStoppable() throws(HikeIntentFailure) {
        switch recorder.phase {
        case .waitingForFix, .recording, .paused: return
        case .idle: throw .noActiveRecording
        case .saving, .recovering: throw .busyFinishing
        case .failed(let failure): throw .recording(failure)
        }
    }

    private func saveStoppedRecording() async throws(HikeIntentFailure) -> FinishedHikeReport {
        do {
            return Self.report(for: try await recorder.stop())
        } catch let failure as RecordingFailure {
            throw .recording(failure)
        } catch {
            // Logged rather than spoken, as in `fetch(_:)` below, and its own
            // case rather than `.storage`: nothing was read here, a hike was
            // written, and the two failures have nothing to say to each other.
            Self.logger.error(
                "Stopping a recording for an intent failed: \(error.localizedDescription, privacy: .public)"
            )
            throw .couldNotSave
        }
    }

    /// Ends a recording with no line and nothing on it, leaving no draft.
    ///
    /// The recorder reports a discard it could not finish as `.failed`, so
    /// the phase is read back rather than the end assumed.
    private func endEmptyRecording() async throws(HikeIntentFailure) -> StoppedRecordingReport {
        await recorder.discard()
        try throwIfRecorderFailed()
        return .endedEmpty
    }

    /// The recording as it stands.
    ///
    /// A recording still waiting for its first fix counts: the hiker started
    /// it, the GPS is on, and "no hike is being recorded" would be a lie told
    /// during the ten seconds that matter most. A *failed* one does not, and
    /// is reported as the failure — its distance is real but it is no longer
    /// being added to, and reading it back as progress is how somebody walks
    /// another hour on a recording that stopped.
    func currentRecording() async throws(HikeIntentFailure) -> LiveRecordingReport {
        await settleRecorder()
        switch recorder.phase {
        case .waitingForFix, .recording, .paused: return liveReport()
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
            // Carried rather than dropped: the recording screen dims this same
            // card when newer fixes have overtaken the match, and on a densely
            // sampled walk that is routinely true. This surface is the one
            // used when the hiker *cannot* look at the screen, so it is the
            // last place to state a stale match flatly.
            isTrailNameStale: recorder.stats.isCurrentTrailStale,
            sessionID: recorder.sessionID
        )
    }

    /// Waits out a recovery pass before reading ``HikeRecorder/phase``.
    ///
    /// A launch that recovers automatically is in `.recovering` from the
    /// instant the recorder is constructed, whether or not there is anything
    /// to recover — and the launch this whole design exists for is the one the
    /// system makes *in order to* perform an intent. Without this, every
    /// intent on a cold start answers about the launch: "still finishing your
    /// last recording" to somebody who has none, "not recording" to somebody
    /// who is.
    private func settleRecorder() async {
        await recorder.settleAutomaticRecovery()
    }

    /// Turns the recorder's own `.failed` phase into a thrown error.
    ///
    /// The recorder reports refusals by moving to `.failed` rather than by
    /// throwing — the recording screen watches the phase — so an intent that
    /// only awaited `start()` would report a hike underway that never began.
    private func throwIfRecorderFailed() throws(HikeIntentFailure) {
        guard case .failed(let failure) = recorder.phase else { return }
        throw .recording(failure)
    }
}

extension HikeIntentCoordinator: HikeRecordingControlHandling {
    /// Re-checks the recorder when the action runs rather than trusting the
    /// control's last projected value, which may have been rendered before a
    /// recording transition finished.
    ///
    /// The settle comes first for the reason it does in every other
    /// phase-reading entry point, and more so here: a Control Center tap is
    /// the likeliest way of all to launch this process purely to perform an
    /// intent, and the branch below is the one that reads ``phase`` *before*
    /// delegating. Unsettled, a cold tap lands in `.recovering` and answers
    /// "still finishing your last recording" to a hiker who wanted to start
    /// one.
    func toggleHikeRecording(
        canPromptForLocation: Bool
    ) async throws -> HikeRecordingControlOutcome {
        await settleRecorder()
        switch recorder.phase {
        case .idle, .failed:
            // `needsForeground` rather than a test against `.undecided`:
            // reduced accuracy meets a prompt just as foreground-only as an
            // unasked one, and starting anyway would fail with
            // `.preciseLocationRequired` for somebody whose phone is still in
            // their pocket. Skipped once the intent has brought the app
            // forward, which is where `recorder.start()` can put the prompt up
            // for real.
            guard canPromptForLocation || !authorization.needsForeground else {
                return .requiresForegroundAuthorization
            }
            _ = try await startRecording()
        case .waitingForFix, .recording, .paused:
            _ = try await stopRecording()
        case .saving, .recovering:
            throw HikeIntentFailure.busyFinishing
        }
        return .completed
    }
}

// MARK: - Reading what has been walked

extension HikeIntentCoordinator {
    /// The most recent of the outings *Totals* counts: a clocked hike, or
    /// one walk along a saved trail (#942).
    ///
    /// Not the newest `Hike` row, for the reasons ``totals(from:to:)`` is
    /// not a fetch of the day's rows: a trail drawn or saved today has not
    /// been walked, and a walk today along a trail saved last year is dated
    /// by the trail. The newest row read a plan's saved length back as "your
    /// last hike", and passed over the walk the hiker had just come home
    /// from. The latest is the one that started last, which is the date
    /// ``LibraryTotals`` places an outing by, and only among those begun by
    /// now: a timed file whose stamps lie ahead has not been walked yet, and
    /// is passed over until it has (#1703).
    ///
    /// A recording still being walked is not one — the sweep leaves drafts
    /// out — and a hike asked about by name is ``finishedHike(withID:)``'s,
    /// which answers for any saved row, walked or not.
    func lastOuting() async throws(HikeIntentFailure) -> FinishedHikeReport {
        let library = try await readLibrary()
        let trails = Dictionary(
            library.hikes.map { ($0.hikeID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // A walk whose trail the sweep did not return — its row not synced
        // down yet — has no name to be reported by, and is passed over.
        let latest = library.outings
            .compactMap { outing in trails[outing.hikeID].map { (outing: outing, trail: $0) } }
            .max { $0.outing.date < $1.outing.date }
        guard let latest else {
            // A library of plans is not an empty one, and saying it is would
            // contradict the sheet the hiker opens next.
            throw library.hikes.isEmpty ? .noHikesYet : .nothingWalkedYet
        }
        return Self.report(for: latest.outing, along: latest.trail)
    }

    /// What was walked on the calendar day containing `date`.
    func totals(forDayContaining date: Date) async throws(HikeIntentFailure) -> HikeTotalsReport {
        let day = calendar.startOfDay(for: date)
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else {
            // Only reachable for a date the calendar cannot step from, which
            // is not a state the hiker can be told anything useful about —
            // and not a store failure, so not `.storage`, whose own sentence
            // would claim their hikes could not be read.
            throw .unknownDay
        }
        return try await totals(from: day, to: next)
    }

    /// The outings *Totals* counts, placed by their own dates, between
    /// `start` and `end` (#751), and begun by now: today asked in the
    /// morning leaves out an outing stamped for this evening (#1703).
    ///
    /// Not a fetch of the `Hike`s dated in the interval: a trail drawn or
    /// saved today has not been walked, and a walk today along a trail saved
    /// last year is dated by the trail. ``LibraryTotals/outings(hikes:walks:)``
    /// is the one place that decides what a walk is — clocked hikes, walks
    /// by what they covered, an afternoon recorded and followed at once
    /// counted once — so Siri and the Totals screen give the same answer.
    ///
    /// The sweep reads the whole library, off the main actor, rather than
    /// the interval's rows: a walk in the interval can overlap a recording
    /// whose `date` is outside it, and the overlap is what keeps it from
    /// counting twice.
    func totals(from start: Date, to end: Date) async throws(HikeIntentFailure) -> HikeTotalsReport {
        let library = try await readLibrary()
        let outings = library.outings.filter { $0.date >= start && $0.date < end }
        return HikeTotalsReport(
            hikeCount: outings.count,
            distance: Measurement(
                value: outings.reduce(0) { $0 + $1.distanceMeters },
                unit: .meters
            )
        )
    }

    /// Today, by the hiker's own calendar and the injected clock.
    func totalsForToday() async throws(HikeIntentFailure) -> HikeTotalsReport {
        try await totals(forDayContaining: clock())
    }

    /// The whole library as ``LibraryTotalsSweep`` reads and counts it, off
    /// the main actor, for the two questions about what has been walked:
    /// every hike, and the outings walked by the injected clock's now.
    private func readLibrary() async throws(HikeIntentFailure) -> (
        hikes: [LibraryHikeFacts], outings: [LibraryOuting]
    ) {
        do {
            return try await LibraryTotalsSweep.outings(from: container, asOf: clock(), using: libraryReads)
        } catch {
            // As in `fetch(_:)`: logged, not carried, because the failure is
            // read out loud.
            Self.logger.error("Reading hikes for an intent failed: \(error.localizedDescription, privacy: .public)")
            throw .storage
        }
    }

    /// A context per query rather than one held for the coordinator's life:
    /// these are read-only fetches minutes or days apart, and a long-lived
    /// context would keep serving whatever it had registered the last time an
    /// intent ran — including hikes deleted since.
    private func fetch(
        _ descriptor: FetchDescriptor<Hike>
    ) throws(HikeIntentFailure) -> [Hike] {
        do {
            return try ModelContext(container).fetch(descriptor)
        } catch {
            // Logged rather than carried into the failure: SwiftData's message
            // is written for a developer, and everything a `HikeIntentFailure`
            // holds is read out loud.
            Self.logger.error("Reading hikes for an intent failed: \(error.localizedDescription, privacy: .public)")
            throw .storage
        }
    }

    /// Every finished hike, newest first, as reports.
    ///
    /// The whole store rather than a page of it. A hiker's library is tens or
    /// hundreds of rows, and everything this read feeds wants all of them:
    /// Spotlight indexes every hike, and the App Group catalogue that the
    /// entity query matches names against is a copy of the whole library — so
    /// paging would buy a second code path and no work saved.
    ///
    /// Read off the main actor, in a context of its own, through the same
    /// seam as ``readLibrary()``. A report decodes no route — its clock is a
    /// column of the row (#1025) — but this is still a fetch of every hike in
    /// the library, which the two launch sweeps that used to read it each
    /// made on the main actor while the map was coming up (#999).
    func finishedHikes() async throws(HikeIntentFailure) -> [FinishedHikeReport] {
        do {
            return try await Self.readFinishedHikes(from: container, using: libraryReads)
        } catch {
            // As in `fetch(_:)`: logged, not carried, because the failure is
            // read out loud.
            Self.logger.error("Reading hikes for an intent failed: \(error.localizedDescription, privacy: .public)")
            throw .storage
        }
    }

    /// The finished ones of every hike `reads` returns, newest first.
    ///
    /// `@concurrent`, because a `nonisolated async` function runs on its
    /// caller's executor, and its one caller, ``finishedHikes()``, is on the
    /// main actor. Filtered and sorted here rather than by a predicate,
    /// because the rows come through ``LibraryTotalsSweep/Reads``, which is
    /// how a suite sees where the read ran. Only what leaves is `Sendable`:
    /// the context and its hikes are made, read and dropped inside this call.
    @concurrent
    nonisolated private static func readFinishedHikes(
        from container: ModelContainer,
        using reads: LibraryTotalsSweep.Reads
    ) async throws -> [FinishedHikeReport] {
        assertOffMainThread("Reading the whole library must stay off the main thread")
        return try reads.hikes(ModelContext(container))
            .filter { !$0.isRecording }
            .map(report(for:))
            .sorted { $0.date > $1.date }
    }

    /// The named hikes, in the order asked for, skipping any that are gone.
    ///
    /// Silent about a missing one on purpose: an entity identifier can outlive
    /// the hike it names — a shortcut built last month, a Spotlight result for
    /// a deleted walk — and the right answer to "resolve these" is the ones
    /// that still exist rather than a failure about the ones that do not.
    func finishedHikes(withIDs ids: [UUID]) throws(HikeIntentFailure) -> [FinishedHikeReport] {
        let descriptor = FetchDescriptor<Hike>(
            predicate: #Predicate { hike in
                !hike.isRecording && ids.contains(hike.id)
            }
        )
        let byID = Dictionary(
            try fetch(descriptor).map { ($0.id, Self.report(for: $0)) },
            uniquingKeysWith: { first, _ in first }
        )
        return ids.compactMap { byID[$0] }
    }

    /// One named hike, or the failure that says it is gone — or, where the
    /// store could not be opened, that the hikes could not be read.
    ///
    /// Unlike ``finishedHikes(withIDs:)`` this is answering a hiker who asked
    /// about a specific walk, and silence would be the wrong answer.
    func finishedHike(withID id: UUID) throws(HikeIntentFailure) -> FinishedHikeReport {
        guard let report = try finishedHikes(withIDs: [id]).first else {
            throw storageIsDurable ? .hikeNotFound : .storage
        }
        return report
    }

    /// Reads the elapsed clock the row stores, ``Hike/durationSeconds``, and
    /// never the route.
    ///
    /// This reaches every finished hike in the library at launch, the hike
    /// just saved, on the main actor, when a recording stops inside an
    /// intent's execution budget, and a hike sent to the watch from its
    /// screen, whose row the watch lists by this same rule. A route is
    /// external storage decoded whole, even to find its first and last
    /// stamps (#1025).
    ///
    /// The answer is the one the hike's detail screen gives: the column is
    /// written by the rule `HikeRouteStatistics` measures *Duration* by, first
    /// stamped point to last and `nil` unless the clock actually ran.
    nonisolated static func report(for hike: Hike) -> FinishedHikeReport {
        FinishedHikeReport(
            id: hike.id,
            title: hike.displayTitle,
            date: hike.date,
            distance: hike.distance,
            duration: hike.durationSeconds
        )
    }

    /// An outing by the figures *Totals* sums for it, so the two cannot
    /// disagree about how far it went, or about when it began: a clocked
    /// hike's first stamp, not a date its file's metadata gave the row.
    ///
    /// Its time is the one its own screen shows. A clocked hike's is its
    /// clock, first stamp to last — the figure ``report(for:)`` reads off the
    /// row, so *Last Hike* and *Hike Summary* say the same of one
    /// recording. A walk's is its active time, the figure its History row
    /// speaks, and never the clock of the recording or file its trail came
    /// from.
    private static func report(
        for outing: LibraryOuting,
        along trail: LibraryHikeFacts
    ) -> FinishedHikeReport {
        let seconds = outing.isWalk ? outing.movingSeconds : trail.clock?.duration
        return FinishedHikeReport(
            id: trail.hikeID,
            title: trail.title,
            date: outing.date,
            distance: Measurement(value: outing.distanceMeters, unit: .meters),
            duration: seconds.flatMap { $0 > 0 ? $0 : nil }
        )
    }
}

// MARK: - The panel's own buttons

/// What a tap on the Live Activity does, which is the same pause and resume
/// every other entry point already delegates here for.
///
/// Separate from ``HikeRecordingControlHandling`` because the two answer
/// different questions with different escape routes: a Control Center tap can
/// continue in the foreground and ask Core Location for what it needs, and a
/// Lock Screen tap cannot — so this one never throws and reports a refusal the
/// panel can draw instead. See ``HikeActivityControlRefusal``.
extension HikeIntentCoordinator: HikeActivityControlHandling {
    func performHikeActivityControl(
        _ action: HikeActivityControlAction
    ) async -> HikeActivityControlOutcome {
        do {
            switch action {
            case .pause: _ = try await pauseRecording()
            case .resume: _ = try await resumeRecording()
            }
            return .completed
        } catch {
            let refusal = Self.refusal(for: error)
            // Said on the panel, because there is nowhere else to say it. The
            // controller decides whether it is cheap enough to push now.
            recorder.liveActivityController?.noteControlRefusal(refusal)
            return .refused(refusal)
        }
    }

    /// The failure, in the words the panel has room for.
    ///
    /// `.preciseLocationRequired` is the one that matters and the reason this
    /// mapping exists: `resume()` calls `requestTemporaryFullAccuracy()`, that
    /// prompt cannot be shown from the background, and a tap that did nothing
    /// and said nothing is the failure mode this app eliminated in the tile
    /// pipeline.
    private static func refusal(for failure: HikeIntentFailure) -> HikeActivityControlRefusal {
        switch failure {
        case .recording(.preciseLocationRequired): .needsPreciseLocation
        case .noActiveRecording, .notPaused, .alreadyRecording: .notRecording
        default: .failed
        }
    }
}
