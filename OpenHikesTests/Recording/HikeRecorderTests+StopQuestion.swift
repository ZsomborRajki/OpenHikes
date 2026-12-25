//
//  HikeRecorderTests+StopQuestion.swift
//  OpenHikesTests
//
//  The question both of a recording's Stops ask — the bar's and the map
//  capsule's — read off a real recording: what it asks, what it opens the
//  name field with, and what it sends when the recording ends. The rule it
//  asks by is ``RecordingStopStep``'s, pinned in `RecordingStopTests.swift`
//  and `HikeRecorderTests+Stop.swift`. See ``RecordingStopQuestion``.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeRecorderTests {
    @Test("Stop ends a recording with nothing in it, asks nothing, and says it went")
    func stopQuestionEndsAnEmptyRecording() async throws {
        let recorder = makeRecorder()
        let endings = EventFeed<ActivityEnding>()
        let sent = FeedReader(endings.events())
        let question = RecordingStopQuestion(recorder: recorder, endings: endings)
        await recorder.start()
        let draftID = try #require(recorder.currentHike?.id)

        await question.ask()

        #expect(recorder.phase == .idle)
        #expect(!question.isAskingName)
        #expect(!question.isConfirmingDiscard)
        await settleDelegateHop(until: "the discard to be sent") { !sent.received.isEmpty }
        #expect(sent.received == [.recordingDiscarded(hikeID: draftID)])
    }

    @Test("Stop on a recording that cannot be read says so and ends nothing, and the next one ends it")
    func stopQuestionSaysItCouldNotRead() async throws {
        let recorder = makeRecorder()
        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed())
        await recorder.start()
        let journal = try #require(recorder.journal)
        try setPermissions(0, at: journal.journalURL)

        await question.ask()
        #expect(question.isConfirmingDiscard)
        #expect(question.couldNotRead)
        #expect(recorder.phase == .waitingForFix)

        question.isConfirmingDiscard = false
        try setPermissions(0o600, at: journal.journalURL)
        await question.ask()
        #expect(!question.couldNotRead)
        #expect(recorder.phase == .idle, "read, it has nothing in it")
    }

    @Test("Stop asks a recording with a line for its name, offering one in the field")
    func stopQuestionAsksForAName() async {
        let recorder = makeRecorder()
        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed())
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))

        await question.ask()

        #expect(question.isAskingName)
        #expect(question.offeredTitle?.isEmpty == false)
        #expect(question.nameDraft == question.offeredTitle, "the field opens holding the offered name")
        #expect(recorder.phase == .recording, "asking ends nothing")
    }

    @Test("Save keeps the recording under the name typed over the offered one, and says which hike")
    func stopQuestionSavesTheTypedName() async throws {
        let recorder = makeRecorder()
        let endings = EventFeed<ActivityEnding>()
        let sent = FeedReader(endings.events())
        let question = RecordingStopQuestion(recorder: recorder, endings: endings)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        await question.ask()

        question.nameDraft = "Summit Day"
        await question.save()

        await settleDelegateHop(until: "the save to be sent") { !sent.received.isEmpty }
        guard case let .recordingSaved(hikeID) = try #require(sent.received.first) else {
            Issue.record("a save should be sent as one, sent \(sent.received)")
            return
        }
        let saved = try Fixture.hike(hikeID, in: container.mainContext)
        #expect(saved.displayTitle == "Summit Day")
        #expect(recorder.phase == .idle)
    }

    /// The card's *Retry Save* lands where Stop's save lands, so a saved
    /// recording opens one way whichever save wrote it. A failed save sends
    /// nothing: the ending that follows it is the retry's, and it comes first.
    @Test("a retried save is sent as Stop's save is, and the failed one sends nothing")
    func stopQuestionSendsARetriedSave() async throws {
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [2])
        let recorder = makeRecorder(saveModelContext: saver.save)
        let endings = EventFeed<ActivityEnding>()
        let sent = FeedReader(endings.events())
        let question = RecordingStopQuestion(recorder: recorder, endings: endings)
        await recorder.start()
        let draftID = try #require(recorder.currentHike?.id)
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        await question.ask()

        await question.save()
        #expect(recorder.canRetrySave, "the scripted refusal should fail the first save")

        await question.retrySave()

        await settleDelegateHop(until: "the retried save to be sent") { !sent.received.isEmpty }
        #expect(sent.received == [.recordingSaved(hikeID: draftID)])
        #expect(recorder.phase == .idle)
    }

    /// The name alert's Save is one of the moments the rating prompt is
    /// asked for after. See ``AppReviewPrompt``.
    @Test("a save from the name alert asks for the rating prompt")
    func stopQuestionAsksForARating() async {
        var prompts = 0
        let review = AppReviewPrompt {
            prompts += 1
            return true
        }
        let recorder = makeRecorder()
        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed(), review: review)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        await question.ask()
        #expect(prompts == 0, "asking for a name is not a finish")

        await question.save()

        #expect(recorder.phase == .idle)
        #expect(prompts == 1)
    }

    /// A failed save leaves the hiker past a failure, not a finish, and its
    /// *Retry Save* is not a moment either.
    @Test("a failed save and its retry ask for no rating")
    func stopQuestionAsksNoRatingAfterAFailure() async {
        var prompts = 0
        let review = AppReviewPrompt {
            prompts += 1
            return true
        }
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [2])
        let recorder = makeRecorder(saveModelContext: saver.save)
        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed(), review: review)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        await question.ask()

        await question.save()
        #expect(recorder.canRetrySave, "the scripted refusal should fail the first save")
        await question.retrySave()

        #expect(recorder.phase == .idle)
        #expect(prompts == 0)
    }

    /// The capsule's question can stay up while the watch or an intent ends
    /// the recording it asked about and another starts. An answer given then
    /// is for a recording that has gone, and touches the new one not at all.
    @Test("an answer for a recording that has since ended leaves the next one alone")
    func stopQuestionDropsAStaleAnswer() async throws {
        let recorder = makeRecorder()
        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed())
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        await question.ask()
        #expect(question.isAskingName)

        _ = try await recorder.stop()
        await recorder.start()
        let replacement = try #require(recorder.currentHike?.id)

        question.discardInstead()
        await question.discard()
        #expect(recorder.isActive, "the first recording's Discard must not throw away the second")
        #expect(recorder.currentHike?.id == replacement)

        await question.save()
        #expect(recorder.isActive, "nor its Save stop the second under the first one's name")
    }

    /// The name alert's other way out, and a failed save's.
    @Test("Discard asks first, and throws the recording away only when told to")
    func stopQuestionDiscardsWhenConfirmed() async throws {
        let recorder = makeRecorder()
        let endings = EventFeed<ActivityEnding>()
        let sent = FeedReader(endings.events())
        let question = RecordingStopQuestion(recorder: recorder, endings: endings)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        let draftID = try #require(recorder.currentHike?.id)

        question.confirmDiscard()
        #expect(question.isConfirmingDiscard)
        #expect(recorder.phase == .recording, "asking throws nothing away")

        await question.discard()

        #expect(recorder.phase == .idle)
        await settleDelegateHop(until: "the discard to be sent") { !sent.received.isEmpty }
        #expect(sent.received == [.recordingDiscarded(hikeID: draftID)])
    }
}
