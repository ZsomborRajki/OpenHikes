//
//  RecordingResumeMarkTests.swift
//  OpenHikesTests
//
//  Which of the phone's fixes opens a run after a pause — see
//  ``RecordingResumeMark``. The recorder's half is in
//  `HikeRecorderTests+Stop.swift` and `HikeRecorderTests+Recovery.swift`.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Recording resume mark")
struct RecordingResumeMarkTests {
    private let resumedAt = Date(timeIntervalSince1970: 1_750_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        resumedAt.addingTimeInterval(seconds)
    }

    private func point(at seconds: TimeInterval, _ flags: RecordingPointFlags = []) -> RecordingPoint {
        RecordingPoint(latitude: 47.63, longitude: 12.86, timestamp: at(seconds), horizontalAccuracy: 8, flags: flags)
    }

    @Test("a Resume marks the phone's next fix, and only that one")
    func resumeMarksOneFix() {
        var mark = RecordingResumeMark()
        let beforeAnyResume = mark.take(forFixAt: at(1))

        mark.resume(at: resumedAt)
        let first = mark.take(forFixAt: at(30))
        let second = mark.take(forFixAt: at(40))

        #expect(!beforeAnyResume)
        #expect(first)
        #expect(!second)
    }

    @Test("a widget fix the merge marked opens the run, unless the phone's replaces it", arguments: [
        (seconds: 4.0, marked: true),
        (seconds: RecordingPreparation.widgetDuplicateSeconds, marked: true),
        (seconds: 5.5, marked: false),
        (seconds: 40.0, marked: false),
        (seconds: -12.0, marked: true),
    ])
    func widgetOpener(phoneFixSecondsAfterWidget seconds: Double, marked: Bool) {
        var mark = RecordingResumeMark()
        mark.resume(at: resumedAt)

        mark.read(merged: [point(at: -900), point(at: 20, [.widgetSourced, .resumed])])
        let opener = mark.widgetOpenerAt
        let taken = mark.take(forFixAt: at(20 + seconds))

        #expect(opener == at(20))
        #expect(taken == marked)
        #expect(!mark.isPending, "spent either way")
    }

    @Test("only a marked fix after the Resume is an opener")
    func onlyAMarkedFixAfterTheResumeOpens() {
        var mark = RecordingResumeMark()
        mark.resume(at: resumedAt)

        // A widget fix the journal did not mark, and a marked one from before
        // this Resume: a recovery's paused walk has no pause on record.
        mark.read(merged: [point(at: -900, [.widgetSourced, .resumed]), point(at: 20, .widgetSourced)])
        let opener = mark.widgetOpenerAt
        let taken = mark.take(forFixAt: at(60))

        #expect(opener == nil)
        #expect(taken)
    }

    @Test("a merge read before a Resume changes nothing")
    func mergeWithoutAResume() {
        var mark = RecordingResumeMark()

        mark.read(merged: [point(at: 20, [.widgetSourced, .resumed])])

        #expect(mark == RecordingResumeMark())
    }

    @Test("a Resume forgets the opener of the one before")
    func resumeAgainForgetsTheOpener() {
        var mark = RecordingResumeMark()
        mark.resume(at: resumedAt)
        mark.read(merged: [point(at: 20, [.widgetSourced, .resumed])])

        mark.resume(at: at(600))
        let opener = mark.widgetOpenerAt
        let taken = mark.take(forFixAt: at(700))

        #expect(opener == nil)
        #expect(taken)
    }

    @Test("a relaunch after a Resume with no fix since marks its first fix")
    func recoveryAfterAResume() {
        let pauses = [RecordingPauseInterval(startedAt: at(-600), endedAt: resumedAt)]

        var mark = RecordingResumeMark.afterRecovery(points: [point(at: -700)], pauses: pauses)
        let pending = mark.isPending
        let taken = mark.take(forFixAt: at(30))

        #expect(pending)
        #expect(taken)
    }

    @Test("a relaunch after a Resume the widget's fix opened marks only a fix that replaces it")
    func recoveryAfterTheWidgetsOpener() {
        let pauses = [RecordingPauseInterval(startedAt: at(-600), endedAt: resumedAt)]
        let points = [point(at: -700), point(at: 20, [.widgetSourced, .resumed])]

        var mark = RecordingResumeMark.afterRecovery(points: points, pauses: pauses)
        let opener = mark.widgetOpenerAt
        let taken = mark.take(forFixAt: at(60))

        #expect(opener == at(20))
        #expect(!taken)
    }

    @Test("a relaunch owes no mark the phone's own fix already carries, nor any without a pause behind it")
    func recoveryOwesNothing() {
        let ended = [RecordingPauseInterval(startedAt: at(-600), endedAt: resumedAt)]
        let open = [RecordingPauseInterval(startedAt: at(-600), endedAt: nil)]
        let walkedOn = [point(at: -700), point(at: 10, .resumed), point(at: 20)]

        #expect(!RecordingResumeMark.afterRecovery(points: walkedOn, pauses: ended).isPending)
        #expect(!RecordingResumeMark.afterRecovery(points: [point(at: -700)], pauses: open).isPending)
        #expect(!RecordingResumeMark.afterRecovery(points: [point(at: -700)], pauses: []).isPending)
    }
}
