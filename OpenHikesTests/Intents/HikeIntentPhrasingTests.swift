//
//  HikeIntentPhrasingTests.swift
//  OpenHikesTests
//
//  What the hiker is told. No rendered length or duration is asserted
//  literally, because it follows the region the machine is set to. What is
//  pinned is that the sentence is built out of the app's own formatting, that a
//  paused hike says so, and that a fact the hiker doesn't have, such as a
//  trail's name, is left out and not read back blank.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

@Suite("Hike intent phrasing")
struct HikeIntentPhrasingTests {
    @Test("a running recording says how far and how long")
    func aRunningRecordingReadsBackItsProgress() {
        let summary = LiveRecordingReport(
            distance: Measurement(value: 5200, unit: .meters),
            elapsed: 4500,
            isPaused: false,
            trailName: nil,
            isTrailNameStale: false
        ).spokenSummary

        #expect(summary.contains("You’re"))
        #expect(summary.contains(HikeFormat.spokenDuration(4500)))
        #expect(!summary.contains(HikeFormat.duration(4500)))
    }

    @Test("a paused recording says it is paused")
    func aPausedRecordingSaysSo() {
        let summary = LiveRecordingReport(
            distance: Measurement(value: 1000, unit: .meters),
            elapsed: 600,
            isPaused: true,
            trailName: nil,
            isTrailNameStale: false
        ).spokenSummary

        #expect(summary.contains("paused"))
    }

    @Test("a matched trail is named")
    func aMatchedTrailIsNamed() {
        let summary = LiveRecordingReport(
            distance: Measurement(value: 2400, unit: .meters),
            elapsed: 1800,
            isPaused: false,
            trailName: "Kalvarienberg",
            isTrailNameStale: false
        ).spokenSummary

        #expect(summary.contains("on Kalvarienberg"))
        #expect(!summary.contains("last on"))
    }

    @Test("a match newer fixes have overtaken is hedged rather than stated")
    func aStaleTrailIsHedged() {
        let summary = LiveRecordingReport(
            distance: Measurement(value: 2400, unit: .meters),
            elapsed: 1800,
            isPaused: false,
            trailName: "Kalvarienberg",
            isTrailNameStale: true
        ).spokenSummary

        #expect(summary.contains("last on Kalvarienberg"))
    }

    @Test("a trail matched to an unnamed way is left out rather than read as blank")
    func anEmptyTrailNameIsOmitted() {
        let summary = LiveRecordingReport(
            distance: Measurement(value: 2400, unit: .meters),
            elapsed: 1800,
            isPaused: false,
            trailName: "",
            isTrailNameStale: false
        ).spokenSummary

        #expect(!summary.contains(" on "))
    }

    @Test("a finished hike is named, measured and dated")
    func aFinishedHikeReadsBackInFull() {
        let summary = SharedHikeSummary(
            id: UUID(),
            name: "Ridge Loop",
            date: Date(timeIntervalSince1970: 1_750_000_000),
            distanceMeters: 8000,
            durationSeconds: 7200
        ).spokenSummary

        #expect(summary.hasPrefix("Ridge Loop:"))
        #expect(summary.contains(HikeFormat.spokenDuration(7200)))
    }

    @Test("an imported route with no clock reports distance without a duration")
    func aHikeWithoutAClockOmitsItsDuration() {
        let summary = SharedHikeSummary(
            id: UUID(),
            name: "Imported Track",
            date: Date(timeIntervalSince1970: 1_750_000_000),
            distanceMeters: 8000
        ).spokenSummary

        #expect(summary.hasPrefix("Imported Track:"))
        #expect(!summary.contains(" in "))
    }

    @Test("a day with nothing on it says so instead of reading out a zero")
    func anEmptyDayIsSaidPlainly() {
        let summary = HikeTotalsReport(
            hikeCount: 0,
            distance: Measurement(value: 0, unit: .meters)
        ).spokenSummary(for: "today")

        #expect(summary == "You haven’t recorded a hike today.")
    }

    @Test("one hike is singular and several are not")
    func theHikeCountAgreesWithItself() {
        let one = HikeTotalsReport(
            hikeCount: 1,
            distance: Measurement(value: 4000, unit: .meters)
        ).spokenSummary(for: "today")
        let several = HikeTotalsReport(
            hikeCount: 3,
            distance: Measurement(value: 12_000, unit: .meters)
        ).spokenSummary(for: "today")

        #expect(one.contains("1 hike "))
        #expect(several.contains("3 hikes"))
    }

    @Test("a refusal carries both what went wrong and what to do about it")
    func aRefusalCarriesItsRecovery() {
        let failure = HikeIntentFailure.couldNotSave

        #expect(failure.errorDescription?.isEmpty == false)
        #expect(failure.recoverySuggestion?.contains("Open OpenHikes") == true)
    }

    /// The description and the recovery suggestion are read aloud in one
    /// breath, so neither may carry SwiftData's own words.
    @Test("a store failure is spoken in the app's words rather than the store's")
    func aStoreFailureDoesNotReadOutItsOwnDiagnostics() {
        let storage = HikeIntentFailure.storage

        #expect(storage.recoverySuggestion == "Open OpenHikes to check on your hikes.")
    }

    @Test("a recording that could not be read is not called too short to save")
    func anUnreadRecordingIsSpokenAsOne() {
        let failure = HikeIntentFailure.couldNotReadRecording

        #expect(failure.errorDescription == "Your recording can’t be read right now.")
        #expect(failure.recoverySuggestion == "Try again in a moment.")
    }

    @Test("a recorder failure is passed through in the recorder's own words")
    func aRecorderFailureKeepsItsWording() {
        let failure = HikeIntentFailure.recording(.locationDenied)

        #expect(
            failure.errorDescription == RecordingFailure.locationDenied.errorDescription
        )
        #expect(
            failure.recoverySuggestion
                == RecordingFailure.locationDenied.recoverySuggestion
        )
    }
}
