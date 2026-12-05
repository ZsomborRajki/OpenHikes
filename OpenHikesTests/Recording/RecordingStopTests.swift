//
//  RecordingStopTests.swift
//  OpenHikesTests
//
//  What a tap on Stop asks, by what the recording holds, and whose name the
//  save writes, by what the alert's field says when it is saved.
//
//  The second half is the one with a history: a field that opened holding
//  the default once sent it through as a typed name, and every hike saved
//  without typing was flagged as named by hand. The field holds the offered
//  name again, so each way of leaving it alone is pinned here.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Recording stop")
struct RecordingStopTests {
    private static let offered = "Schönau am Königssee – Malerwinkel Loop – 20 Nov 2026"

    @Test("a recording with a line to save is asked for its name")
    func aLineIsNamed() {
        #expect(RecordingStopStep(hasWalkedLeg: true, holdsKeepsakes: false) == .askName)
        #expect(RecordingStopStep(hasWalkedLeg: true, holdsKeepsakes: true) == .askName)
    }

    /// A recording started by mistake. There is nothing to name and nothing
    /// to lose, so there is nothing to ask.
    @Test("a recording with no line and nothing on it is ended without a question")
    func anEmptyRecordingIsEnded() {
        #expect(RecordingStopStep(hasWalkedLeg: false, holdsKeepsakes: false) == .endEmpty)
    }

    /// It cannot be saved, and the photograph has no second copy.
    @Test("a recording with no line but a photograph or a place on it asks before it goes")
    func keepsakesAreAskedAbout() {
        #expect(RecordingStopStep(hasWalkedLeg: false, holdsKeepsakes: true) == .confirmDiscard)
    }

    @Test("the line Stop names is the line a recording is prepared from", arguments: [0, 1, 2, 3])
    func theLineIsPreparationsOwn(pointCount: Int) {
        let start = Date(timeIntervalSinceReferenceDate: 817_000_000)
        let points = (0..<pointCount).map { step in
            RecordingPoint(
                latitude: 47.6 + Double(step) * 0.001,
                longitude: 12.98,
                timestamp: start.addingTimeInterval(Double(step) * 60),
                horizontalAccuracy: 8
            )
        }
        let step = RecordingStopStep(hasWalkedLeg: RecordingPreparation.hasWalkedLeg(points), holdsKeepsakes: false)

        if pointCount < 2 {
            #expect(throws: RecordingFailure.tooShort) {
                try RecordingPreparation.prepare(points: points, startedAt: start)
            }
            #expect(step == .endEmpty)
        } else {
            #expect(throws: Never.self) {
                try RecordingPreparation.prepare(points: points, startedAt: start)
            }
            #expect(step == .askName)
        }
    }

    /// Two points, and the leg between them is the pause, which is neither
    /// distance nor trail: saved, it was a hike of 0 m that no map drew.
    @Test("a line whose only leg is a pause is not prepared, for Stop or for the save")
    func aPausedLegIsNotALine() async {
        let start = Date(timeIntervalSinceReferenceDate: 817_000_000)
        let points = [
            RecordingPoint(latitude: 47.6, longitude: 12.98, timestamp: start, horizontalAccuracy: 8),
            RecordingPoint(
                latitude: 47.61,
                longitude: 12.98,
                timestamp: start.addingTimeInterval(600),
                horizontalAccuracy: 8,
                flags: .resumed
            ),
        ]

        #expect(!RecordingPreparation.hasWalkedLeg(points))
        #expect(throws: RecordingFailure.tooShort) {
            try RecordingPreparation.prepare(points: points, startedAt: start)
        }
        await #expect(throws: RecordingFailure.tooShort) {
            try await RecordingPreparation.forSave(points: points, startedAt: start, graph: nil, gapDistances: [:])
        }
    }

    /// The pause a recording begins with, before its first fix, opens no leg:
    /// the walk from the first point to the second is still walked.
    @Test("a line that begins on a resumption is a line")
    func aResumedFirstPointIsALine() throws {
        let start = Date(timeIntervalSinceReferenceDate: 817_000_000)
        let points = [
            RecordingPoint(latitude: 47.6, longitude: 12.98, timestamp: start, horizontalAccuracy: 8, flags: .resumed),
            RecordingPoint(
                latitude: 47.601,
                longitude: 12.98,
                timestamp: start.addingTimeInterval(60),
                horizontalAccuracy: 8
            ),
        ]

        let prepared = try RecordingPreparation.prepare(points: points, startedAt: start)

        #expect(prepared.route.count == 2)
        #expect(prepared.routeLengthMeters > 100)
    }

    @Test("a field left as it opened is not a name anybody typed")
    func anUntouchedFieldIsNotTyped() {
        #expect(RecordingStopName.typed(Self.offered, over: Self.offered) == nil)
        #expect(RecordingStopName.typed("  \(Self.offered)\n", over: Self.offered) == nil)
    }

    /// The offered name is still under it, as the field's placeholder.
    @Test("a field cleared and saved keeps the offered name")
    func aClearedFieldIsNotTyped() {
        #expect(RecordingStopName.typed("", over: Self.offered) == nil)
        #expect(RecordingStopName.typed("  ", over: Self.offered) == nil)
        #expect(RecordingStopName.typed("", over: nil) == nil)
    }

    @Test("a name typed over the offered one is the hiker's")
    func aTypedNameIsTyped() {
        #expect(RecordingStopName.typed("Sunday Walk", over: Self.offered) == "Sunday Walk")
        #expect(RecordingStopName.typed(" Sunday Walk ", over: nil) == "Sunday Walk")
    }

    /// What the text is there for: changing a word rather than typing a name.
    @Test("the offered name with a word changed is the hiker's too")
    func anEditedNameIsTyped() {
        let edited = "Schönau am Königssee – Malerwinkel with Anna – 20 Nov 2026"

        #expect(RecordingStopName.typed(edited, over: Self.offered) == edited)
    }
}
