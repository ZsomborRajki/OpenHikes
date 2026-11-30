//
//  TrailDraftElevationTests+Ordering.swift
//  OpenHikesTests
//
//  Questions the drawing has moved past. A drawing edit cancels the question
//  in flight and, once the drawing settles again, asks a new one, and
//  cancellation is cooperative, so the older answer can arrive while the
//  newer question is still out — see ``HeldHeightSource``. And a question's
//  task is queued behind whatever already waits for the main actor, so an
//  edit can cancel it before it has run at all.
//

import Observation
@testable import OpenHikes
import OpenHikesData
import Testing

extension TrailDraftElevationTests {
    /// A cancelled question that answers late is not the question the spinner
    /// is about. Nothing promises a source returns before its successor is
    /// asked, so the older one answering used to stop the spinner while the
    /// newer one was still out — #933.
    ///
    /// Each question's task is awaited rather than settled on. A cancelled
    /// question that answers changes nothing, so there is no effect to wait
    /// for, and an assertion made before its task has finished would pass
    /// whether or not that task switches the spinner off.
    @Test("a cancelled question answering late leaves its successor's spinner running")
    func aLateCancelledAnswerKeepsTheSpinner() async throws {
        let draft = Self.draft()
        let source = HeldHeightSource()
        let elevation = elevationHolder(of: draft, source: source)
        defer { source.answerAll(with: Heights.all) }

        elevation.drawingDidChange()
        await settleTrailDraft(on: clock, until: "the first question to be asked") { source.outstanding == [1] }
        // Required rather than expected. The answers below go by number, so
        // questions asked out of turn would send each answer to the other
        // task, and the one awaited would wait forever.
        try #require(source.outstanding == [1])
        let older = try #require(elevation.measurement)
        draft.append(Line.at(Line.fifth))
        elevation.drawingDidChange()
        await settleTrailDraft(on: clock, until: "the second question to be asked") { source.outstanding == [1, 2] }
        try #require(source.outstanding == [1, 2])
        let newer = try #require(elevation.measurement)
        #expect(elevation.isMeasuring, "both questions are out")

        source.answer(1, with: Heights.all)
        await older.value

        #expect(source.outstanding == [2])
        #expect(elevation.isMeasuring, "the question about the line on screen is still out")
        #expect(elevation.summary == nil, "and the cancelled answer was not kept")

        source.answer(2, with: Heights.all)
        await newer.value

        #expect(!elevation.isMeasuring)
        #expect(source.askedCounts == [Line.all.count, Line.all.count + 1])
        #expect(try #require(elevation.summary).gainMeters == Heights.climbed)
    }

    /// A question cancelled before its task has run asks the source nothing.
    /// Asked anyway, the live source reads the squares held on disk, and can
    /// start a read of the server's list that outlives the question.
    ///
    /// The clear is queued from inside the settle, as the spinner goes up,
    /// and the question's task is made just after it. So the clear runs
    /// first, as an edit already queued for the main actor would, rather than
    /// racing the task. The task is then awaited, because a question that
    /// was asked would have answered by the time it finished.
    @Test("a question cancelled before its task runs asks the source nothing")
    func aQuestionCancelledBeforeItRunsAsksNothing() async throws {
        let draft = Self.draft()
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)
        let cancelled = CancelledQuestion()

        elevation.drawingDidChange()
        await settleDelegateHop(until: "the change to start its quiet period") { clock.pendingWaits == 1 }
        withObservationTracking {
            _ = elevation.isMeasuring
        } onChange: {
            Task { @MainActor in
                cancelled.task = elevation.measurement
                elevation.clear()
            }
        }
        clock.advance(by: Self.quietPeriod)
        await settleDelegateHop(until: "the question to be cancelled") { cancelled.task != nil }
        let question = try #require(cancelled.task)
        await question.value

        #expect(question.isCancelled)
        #expect(source.askedCounts.isEmpty, "the cancelled question asked nothing")
        #expect(!elevation.isMeasuring)
        #expect(elevation.summary == nil)
    }

    /// The question the clear above cancelled, kept so the case can await
    /// its task.
    final class CancelledQuestion {
        var task: Task<Void, Never>?
    }
}
