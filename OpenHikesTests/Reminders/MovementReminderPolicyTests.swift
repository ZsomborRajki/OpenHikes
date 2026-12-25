//
//  MovementReminderPolicyTests.swift
//  OpenHikesTests
//
//  ``MovementReminderPolicy``'s rules, fed by hand.
//
//  Every observation is taken into a `let` before it is asserted on: `#expect`
//  captures its expression in an escaping closure, where a `mutating` call
//  does not compile.
//

import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Movement reminder policy")
struct MovementReminderPolicyTests {
    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    @Test("a short walk around the same place is not a resumed hike")
    func toiletTripIsNotAHike() {
        var watch = MovementWatch()
        var reminded = false

        for step in 1...10 {
            let wander = Double(step % 4) * 20
            let says = watch.observe(
                awayMeters: wander,
                at: start.addingTimeInterval(Double(step) * 60)
            )
            reminded = reminded || says
        }

        #expect(!reminded, "eighty metres of wandering is a lunch stop, not a hike")
    }

    @Test("half a kilometre from the pause is a reminder")
    func distanceCrossingReminds() {
        var watch = MovementWatch()

        let halfway = watch.observe(awayMeters: 300, at: start)
        let crossing = watch.observe(
            awayMeters: MovementReminderPolicy.awayMeters,
            at: start.addingTimeInterval(600)
        )

        #expect(!halfway)
        #expect(crossing)
    }

    @Test("cycling pace reminds before the distance rule would")
    func paceCrossingReminds() {
        var watch = MovementWatch()

        let atThePause = watch.observe(awayMeters: 0, at: start)
        let burst = watch.observe(
            awayMeters: MovementReminderPolicy.paceMeters,
            at: start.addingTimeInterval(MovementReminderPolicy.paceWindow - 1)
        )

        #expect(!atThePause)
        #expect(burst, "two hundred and fifty metres in under two minutes is a bike or a bus")
    }

    @Test("the pace rule ignores what arrives outside its window")
    func slowerThanTheWindowDoesNotRemind() {
        var watch = MovementWatch()

        let atThePause = watch.observe(awayMeters: 0, at: start)
        let slow = watch.observe(
            awayMeters: MovementReminderPolicy.paceMeters,
            at: start.addingTimeInterval(MovementReminderPolicy.paceWindow * 3)
        )

        #expect(!atThePause)
        #expect(!slow)
    }

    /// Without re-anchoring, the same ground would argue for every reminder
    /// after the quiet period.
    @Test("a second reminder needs another crossing as well as the quiet period")
    func repeatsNeedNewGroundAndTime() {
        var watch = MovementWatch()
        let first = watch.observe(awayMeters: 600, at: start)
        _ = watch.spendReminder(at: start)
        let afterQuiet = start.addingTimeInterval(MovementReminderPolicy.quietFor + 60)

        let nearby = watch.observe(awayMeters: 700, at: afterQuiet)
        let further = watch.observe(awayMeters: 1200, at: afterQuiet.addingTimeInterval(60))

        #expect(first)
        #expect(!nearby, "a hundred metres further on is not a second departure")
        #expect(further)
    }

    @Test("the quiet period holds even when the hiker keeps going")
    func quietPeriodHolds() {
        var watch = MovementWatch()
        let first = watch.observe(awayMeters: 600, at: start)
        _ = watch.spendReminder(at: start)

        let tooSoon = watch.observe(
            awayMeters: 2000,
            at: start.addingTimeInterval(MovementReminderPolicy.quietFor - 60)
        )

        #expect(first)
        #expect(!tooSoon)
    }

    @Test("one pause is worth three reminders at most")
    func remindersAreCapped() {
        var watch = MovementWatch()
        var sent = 0
        var away = 0.0
        var now = start

        for _ in 1...10 {
            away += MovementReminderPolicy.awayMeters * 2
            now = now.addingTimeInterval(MovementReminderPolicy.quietFor + 60)
            if watch.observe(awayMeters: away, at: now), watch.spendReminder(at: now) != nil { sent += 1 }
        }

        #expect(sent == MovementReminderPolicy.maximumReminders)
        #expect(watch.isSpent)
        #expect(watch.remindersSent == MovementReminderPolicy.maximumReminders)
    }

    // MARK: Earning and spending

    @Test("an attempt spends nothing until its reminder goes out")
    func anAttemptSpendsNothing() {
        var watch = MovementWatch()

        let attempt = watch.observe(awayMeters: 600, at: start)

        #expect(attempt)
        #expect(watch.remindersSent == 0)
        #expect(600.0.isApproximatelyEqual(to: watch.owedMeters ?? .nan, absoluteTolerance: 0.001))
    }

    @Test("a refused attempt keeps its ground for the next one")
    func aRefusedAttemptKeepsItsGround() {
        var watch = MovementWatch()
        _ = watch.observe(awayMeters: 600, at: start)

        let again = watch.observe(
            awayMeters: 650,
            at: start.addingTimeInterval(MovementReminderPolicy.quietFor + 60)
        )

        #expect(again, "fifty metres further on, and all six hundred are still unreported")
    }

    @Test("a refused attempt holds the next one off for the quiet period")
    func aRefusedAttemptStartsTheQuietPeriod() {
        var watch = MovementWatch()
        _ = watch.observe(awayMeters: 600, at: start)

        let tooSoon = watch.observe(
            awayMeters: 2000,
            at: start.addingTimeInterval(MovementReminderPolicy.quietFor - 60)
        )

        #expect(!tooSoon)
        #expect(
            2000.0.isApproximatelyEqual(to: watch.owedMeters ?? .nan, absoluteTolerance: 0.001),
            "the reminder waiting moves with the hiker"
        )
    }

    @Test("refused attempts never reach the cap")
    func refusedAttemptsDoNotCount() {
        var watch = MovementWatch()
        var attempts = 0
        var now = start

        for step in 1...10 {
            now = now.addingTimeInterval(MovementReminderPolicy.quietFor + 60)
            if watch.observe(awayMeters: 600 * Double(step), at: now) { attempts += 1 }
        }

        #expect(attempts == 10)
        #expect(!watch.isSpent)
    }

    @Test("a reading that no longer earns a reminder takes the waiting one away")
    func aReturnLeavesNothingOwed() {
        var watch = MovementWatch()
        _ = watch.observe(awayMeters: 600, at: start)

        _ = watch.observe(awayMeters: 100, at: start.addingTimeInterval(300))
        let spent = watch.spendReminder(at: start.addingTimeInterval(360))

        #expect(watch.owedMeters == nil)
        #expect(spent == nil)
        #expect(watch.remindersSent == 0)
    }

    /// What the quiet period holds back here must leave nothing for a return
    /// to the app to post.
    @Test("a reminder that went out leaves nothing owed through its quiet period")
    func aSentReminderLeavesNothingOwed() {
        var watch = MovementWatch()
        _ = watch.observe(awayMeters: 600, at: start)
        _ = watch.spendReminder(at: start)

        let tooSoon = watch.observe(awayMeters: 1200, at: start.addingTimeInterval(60))

        #expect(!tooSoon)
        #expect(watch.owedMeters == nil)
    }

    /// Overlapping attempts: the second finds nothing left to post.
    @Test("a reminder is spent once")
    func aReminderIsSpentOnce() {
        var watch = MovementWatch()
        _ = watch.observe(awayMeters: 600, at: start)

        let first = watch.spendReminder(at: start)
        let second = watch.spendReminder(at: start)

        #expect(first != nil)
        #expect(second == nil)
        #expect(watch.remindersSent == 1)
    }

    @Test("the quiet period runs from a reminder that went out late")
    func aLateReminderRestartsTheQuietPeriod() {
        var watch = MovementWatch()
        _ = watch.observe(awayMeters: 600, at: start)
        let postedAt = start.addingTimeInterval(MovementReminderPolicy.quietFor * 3)
        _ = watch.spendReminder(at: postedAt)

        let tooSoon = watch.observe(awayMeters: 1200, at: postedAt.addingTimeInterval(60))
        let afterQuiet = watch.observe(
            awayMeters: 1300,
            at: postedAt.addingTimeInterval(MovementReminderPolicy.quietFor + 60)
        )

        #expect(!tooSoon)
        #expect(afterQuiet)
    }

    @Test("a reminder never moves the quiet period back")
    func aReminderNeverShortensTheQuietPeriod() {
        var watch = MovementWatch()
        _ = watch.observe(awayMeters: 600, at: start)
        _ = watch.spendReminder(at: start.addingTimeInterval(-3600))

        let tooSoon = watch.observe(awayMeters: 1200, at: start.addingTimeInterval(60))

        #expect(!tooSoon)
    }

    // MARK: Stillness

    @Test("a quarter of an hour without moving suggests a pause")
    func stillnessReminds() {
        var watch = StillnessWatch()

        let atTheStop = watch.observe(isStationary: true, at: start)
        let shortly = watch.observe(
            isStationary: true,
            at: start.addingTimeInterval(MovementReminderPolicy.stillFor - 60)
        )
        let atTheThreshold = watch.observe(
            isStationary: true,
            at: start.addingTimeInterval(MovementReminderPolicy.stillFor)
        )

        #expect(!atTheStop)
        #expect(!shortly)
        #expect(atTheThreshold)
    }

    @Test("the pause suggestion is made once per stop and rearmed by moving")
    func stillnessRemindsOncePerStop() {
        var watch = StillnessWatch()
        let stopped = start.addingTimeInterval(MovementReminderPolicy.stillFor)
        _ = watch.observe(isStationary: true, at: start)
        let first = watch.observe(isStationary: true, at: stopped)

        let again = watch.observe(isStationary: true, at: stopped.addingTimeInterval(60))

        let movedOn = stopped.addingTimeInterval(120)
        let walking = watch.observe(isStationary: false, at: movedOn)
        let stoppedAgain = watch.observe(isStationary: true, at: movedOn.addingTimeInterval(60))
        let secondStop = watch.observe(
            isStationary: true,
            at: movedOn.addingTimeInterval(60 + MovementReminderPolicy.stillFor)
        )

        #expect(first)
        #expect(!again)
        #expect(!walking)
        #expect(!stoppedAgain)
        #expect(secondStop, "the next stop is a stop of its own")
    }
}
