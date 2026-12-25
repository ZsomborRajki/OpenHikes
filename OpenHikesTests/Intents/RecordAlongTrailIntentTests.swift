//
//  RecordAlongTrailIntentTests.swift
//  OpenHikesTests
//
//  What *Record Along a Trail* says back, asserted where the sentence is built,
//  because the dialog cannot be read out of `perform()`. The recording half is
//  `HikeIntentCoordinatorTests`'.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Recording along a named trail")
struct RecordAlongTrailIntentTests {
    private static func report(trailName: String? = nil) -> LiveRecordingReport {
        LiveRecordingReport(
            distance: Measurement(value: 0, unit: UnitLength.meters),
            elapsed: 0,
            isPaused: false,
            trailName: trailName,
            isTrailNameStale: false
        )
    }

    @Test("the dialog names the trail the hiker asked for")
    func speaksTheTrailBack() {
        let spoken = RecordAlongTrailIntent.confirmation(
            following: "Rennsteig",
            recording: Self.report()
        )

        #expect(spoken.contains("Rennsteig"))
    }

    @Test("the matched OSM way does not displace the trail that was named")
    func prefersTheNamedTrailOverTheMatchedOne() {
        let spoken = RecordAlongTrailIntent.confirmation(
            following: "Rennsteig",
            recording: Self.report(trailName: "Unnamed Path")
        )

        #expect(spoken.contains("Rennsteig"))
        #expect(!spoken.contains("Unnamed Path"))
    }

    @Test("an unnamed trail falls back to the plain recording confirmation")
    func fallsBackWhenThereIsNoNameToSpeak() {
        let spoken = RecordAlongTrailIntent.confirmation(
            following: "",
            recording: Self.report()
        )

        #expect(spoken == "Recording your hike.")
    }

    @Test("an unnamed trail still speaks a matched way when there is one")
    func usesTheMatchedWayOnlyAsAFallback() {
        let spoken = RecordAlongTrailIntent.confirmation(
            following: "",
            recording: Self.report(trailName: "Rennsteig")
        )

        #expect(spoken == "Recording your hike on Rennsteig.")
    }
}
