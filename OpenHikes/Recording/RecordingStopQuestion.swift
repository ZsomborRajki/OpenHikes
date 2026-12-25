//
//  RecordingStopQuestion.swift
//  OpenHikes
//
//  The one question a Stop asks, whichever Stop was tapped: the recording
//  screen's bar, the map's capsule (``MapActivityCapsule``) or the Live
//  Activity, whose Stop opens the app
//  (``TrailWidgetDeepLink/stopRecordingURL()``). It is on the model, so that
//  the three cannot come to ask different things.
//
//  What it asks is ``RecordingStopStep``'s rule, and ``RecordingStopAlerts``
//  puts it up. How it ended goes out as an ``ActivityEnding``, for the view
//  that owns the sheet's path.
//

import Foundation
import Observation
import OpenHikesData
import os

@MainActor
@Observable
final class RecordingStopQuestion {
    private let recorder: HikeRecorder
    private let endings: EventFeed<ActivityEnding>
    /// Asked for the App Store's rating prompt after a save from the name
    /// alert, or `nil` for a launch that asks for none.
    private let review: AppReviewPrompt?

    /// Whether the name alert is up.
    var isAskingName = false
    /// Whether the discard question is up.
    var isConfirmingDiscard = false
    /// Whether the discard question is asked only because the recording could
    /// not be read, which it then says: there may be a walk to keep.
    private(set) var couldNotRead = false
    /// What the name alert's field says.
    var nameDraft = ""
    /// The name the alert's field opened with: the one the hike was given on
    /// another device, or else ``suggestedTitle``.
    ///
    /// Taken in ``ask()`` and not where the alert is drawn:
    /// ``HikeRecorder/suggestedTitle()`` reads the live distance, and a body
    /// that read it would run on every accepted fix.
    private(set) var offeredTitle: String?
    /// The app's name for the walk, handed back to
    /// ``HikeRecorder/stop(customName:offeredTitle:)``. Never a given one: it
    /// becomes the `title` that clearing a given name goes back to.
    @ObservationIgnored private var suggestedTitle: String?
    /// The recording the question was asked about, which an answer acts on
    /// only while it is still under way. The watch or an intent can end it and
    /// start another while the question is up, and *Discard Recording* given
    /// for the first must not delete the second.
    @ObservationIgnored private var askedSession: UUID?

    init(recorder: HikeRecorder, endings: EventFeed<ActivityEnding>, review: AppReviewPrompt? = nil) {
        self.recorder = recorder
        self.endings = endings
        self.review = review
    }

    /// What Stop does: asks for a name, asks before throwing away what the
    /// hiker put on a walk with no line, or ends an empty one.
    ///
    /// An interrupted recording is recovered first, because the Live
    /// Activity's Stop can be what launched the app. A walk whose resume was
    /// refused is asked as the paused walk it still is: see
    /// ``HikeRecorder/reopenRefusedResume()``.
    func ask() async {
        await recorder.settleAutomaticRecovery()
        recorder.reopenRefusedResume()
        let step = await recorder.settledStopStep()
        // Read before any suspension, so that both are about one recording.
        askedSession = recorder.sessionID
        couldNotRead = step == .couldNotRead
        switch step {
        case .askName: await askForName()
        case .confirmDiscard, .couldNotRead: isConfirmingDiscard = true
        case .endEmpty: await discard()
        case nil: break
        }
    }

    /// Asks whether to throw the recording away: the *Discard Recording* of a
    /// failed save or an unreadable recording, on the screen of the recording
    /// it is about.
    func confirmDiscard() {
        askedSession = recorder.sessionID
        couldNotRead = false
        isConfirmingDiscard = true
    }

    /// The name alert's *Discard Recording*: asks once more, about the
    /// recording the name was asked for. See ``askedSession``.
    func discardInstead() {
        isConfirmingDiscard = true
    }

    /// Saves the recording under the name typed, or the one offered: see
    /// ``RecordingStopName``.
    ///
    /// Asks for the rating prompt (``AppReviewPrompt``). A retried save does
    /// not: the hiker is past a failure, not a finish.
    func save() async {
        guard isStillAsked() else { return }
        let customName = RecordingStopName.typed(nameDraft, over: offeredTitle)
        do {
            let hike = try await recorder.stop(customName: customName, offeredTitle: suggestedTitle)
            endings.send(.recordingSaved(hikeID: hike.id))
            review?.ask(after: .recordingNamed)
        } catch {
            // The recording is still there, and its screen says why.
            HikeRecorder.logger.error(
                "Recording save failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    /// Saves again after a failed save, and lands where a Stop's save lands.
    func retrySave() async {
        do {
            let hike = try await recorder.retrySave()
            endings.send(.recordingSaved(hikeID: hike.id))
        } catch {
            // Still failed, and its screen still says so.
            HikeRecorder.logger.error(
                "Recording save retry failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    /// Throws the recording away. A discard the recorder refused leaves it
    /// where it was, and says nothing here: its screen does.
    func discard() async {
        guard isStillAsked() else { return }
        let hikeID = recorder.currentHike?.id
        await recorder.discard()
        if recorder.phase == .idle {
            endings.send(.recordingDiscarded(hikeID: hikeID))
        }
    }

    /// Whether the recording under way is the one the question was asked
    /// about: see ``askedSession``. An answer for one that has gone is
    /// dropped.
    private func isStillAsked() -> Bool {
        guard recorder.sessionID == askedSession else {
            HikeRecorder.logger.notice("Stop's answer came after its recording ended; dropped")
            return false
        }
        return true
    }

    /// Opens the name alert holding the offered name. A save that leaves it as
    /// it opened must not mark the hike as named by hand: see
    /// ``RecordingStopName``.
    private func askForName() async {
        suggestedTitle = await recorder.suggestedTitle() ?? recorder.currentHike?.title
        // Fetched, because that is what brings another context's save into the
        // draft, and iCloud's import is one.
        let draft = recorder.sessionID.flatMap { try? recorder.recordingDraft(sessionID: $0) }
        let offered = HikeTitle.bounded(draft?.customName) ?? suggestedTitle
        offeredTitle = offered
        nameDraft = offered ?? ""
        isAskingName = true
    }
}
