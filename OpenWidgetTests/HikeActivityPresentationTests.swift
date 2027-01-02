//
//  HikeActivityPresentationTests.swift
//  OpenWidgetTests
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Hike activity presentation")
struct HikeActivityPresentationTests {
    private static let locale = Locale(identifier: "en_GB")

    private static let recordingAttributes = HikeActivityAttributes.recording(
        sessionID: UUID(),
        title: "Morning walk",
        tintHex: "#34C759"
    )

    private static let followingAttributes = HikeActivityAttributes(
        subject: .following(hikeID: UUID()),
        title: "Thumsee Loop",
        tintHex: "#FF9500",
        routeDistanceMeters: 10_000
    )

    private static let runningRecording = HikeActivityAttributes.ContentState(
        distanceMeters: 4200,
        elevationGainMeters: 320,
        averageSpeedMetersPerSecond: 1.17,
        pointCount: 812,
        elapsedSeconds: 3600
    )

    /// A recording has no end, so a progress bar would be a decoration and the
    /// clock has to run without the app sending anything.
    @Test("a running recording ticks its own clock and shows no progress")
    func runningRecordingTicksItsOwnClock() {
        let presentation = Self.recordingAttributes.presentation(
            for: Self.runningRecording,
            isStale: false,
            locale: Self.locale
        )
        #expect(presentation.secondary == .clock(since: Self.runningRecording.timerStart))
        #expect(presentation.progress == nil)
        #expect(presentation.statusLabel == nil)
        #expect(presentation.primaryCaption == "Distance")
        #expect(presentation.symbolName == "figure.hiking")
    }

    /// A paused clock must not tick, which is the one thing
    /// `Text(timerInterval:)` cannot be told to do.
    @Test("a paused recording stops the clock and says so")
    func pausedRecordingStopsTheClock() {
        var paused = Self.runningRecording
        paused.runState = .paused
        let presentation = Self.recordingAttributes.presentation(
            for: paused,
            isStale: false,
            locale: Self.locale
        )
        #expect(presentation.secondary == .figure(value: "1:00:00", caption: "Elapsed"))
        #expect(presentation.statusLabel == "Paused")
        #expect(presentation.accessibilityLabel.hasSuffix(", Paused"))
    }

    /// The panel a saved hike leaves behind. It has to be distinguishable
    /// from a paused one — the walk is over, and a final card reading
    /// "Paused" would say the opposite.
    @Test("a finished recording says finished, not paused")
    func finishedRecordingIsNotPaused() {
        var finished = Self.runningRecording
        finished.runState = .finished
        let presentation = Self.recordingAttributes.presentation(
            for: finished,
            isStale: false,
            locale: Self.locale
        )
        #expect(!finished.isPaused)
        #expect(!finished.isTicking)
        #expect(presentation.secondary == .figure(value: "1:00:00", caption: "Elapsed"))
        #expect(presentation.statusLabel == "Finished")
        #expect(presentation.symbolName == "checkmark.circle.fill")
        #expect(presentation.accessibilityLabel.hasSuffix(", Finished"))
    }

    @Test("a recording's chips are the widget's, most useful first")
    func recordingChipsMatchTheWidget() {
        let presentation = Self.recordingAttributes.presentation(
            for: Self.runningRecording,
            isStale: false,
            locale: Self.locale
        )
        #expect(presentation.metrics.map(\.kind) == [.ascent, .averageSpeed, .points])
    }

    /// Same truncation rule as the widget: drop the least useful, never
    /// reorder.
    @Test("a narrow family keeps the most useful chips")
    func narrowFamilyKeepsTheMostUsefulChips() {
        let presentation = Self.recordingAttributes.presentation(
            for: Self.runningRecording,
            isStale: false,
            metricLimit: 1,
            locale: Self.locale
        )
        #expect(presentation.metrics.map(\.kind) == [.ascent])
    }

    /// A recording that has just started has no speed and no points, and shows
    /// fewer chips rather than a row of zeroes.
    @Test("a recording with nothing to report omits chips rather than faking them")
    func emptyRecordingOmitsChips() {
        let presentation = Self.recordingAttributes.presentation(
            for: HikeActivityAttributes.ContentState(distanceMeters: 0),
            isStale: false,
            locale: Self.locale
        )
        #expect(presentation.metrics.isEmpty)
    }

    @Test("a followed trail leads with how much of it is done")
    func followingLeadsWithProgress() {
        let presentation = Self.followingAttributes.presentation(
            for: HikeActivityAttributes.ContentState(
                distanceMeters: 6200,
                elevationGainMeters: 540,
                currentElevationMeters: 780,
                offRouteMeters: 8
            ),
            isStale: false,
            locale: Self.locale
        )
        #expect(presentation.primaryValue == "62%")
        #expect(presentation.primaryCaption == "Complete")
        #expect(presentation.progress == 0.62)
        #expect(presentation.statusLabel == nil)
        let remaining = WidgetFormat.length(meters: 3800, locale: Self.locale)
        #expect(presentation.secondary == .figure(value: remaining, caption: "Remaining"))
        #expect(presentation.metrics.map(\.kind) == [.currentElevation, .ascent])
        #expect(presentation.accessibilityValue.words.contains("62 percent complete"))
    }

    /// The panel took a locale and drew "62%" whatever it was. The spoken
    /// figure is still the bare number, which trimming the sign off the drawn
    /// one would have left with a no-break space after it.
    @Test("a followed trail's percentage is written the locale's way and spoken as the number")
    func followingPercentageFollowsTheLocale() {
        let german = Locale(identifier: "de_DE")
        let plain = Self.followingAttributes.presentation(
            for: HikeActivityAttributes.ContentState(distanceMeters: 6200, offRouteMeters: 8),
            isStale: false,
            locale: german
        )
        #expect(plain.primaryValue == "62\u{00A0}%")
        #expect(plain.primaryValue == WidgetFormat.percent(0.62, locale: german))
        #expect(plain.accessibilityValue.words.hasPrefix("62 percent complete,"))

        let walking = Self.followingAttributes.presentation(
            for: HikeActivityAttributes.ContentState(
                distanceMeters: 6200,
                offRouteMeters: 8,
                coveredFractionComplete: 0.5,
                runState: .running
            ),
            isStale: false,
            locale: german
        )
        #expect(walking.primaryValue == "50\u{00A0}%")
        #expect(walking.accessibilityValue.words.hasPrefix("50 percent hiked,"))
    }

    /// VoiceOver reads "km", "ft" and "mph" as letters.
    @Test("the panel's figures are spoken with their units in words", arguments: [
        ("de_DE", ["4,2 Kilometer hiked", "320 Meter", "4,2 Kilometer pro Stunde"], "3,8 Kilometer remaining"),
        ("en_US", ["2.6 miles hiked", "1,050 feet", "2.6 miles per hour"], "2.4 miles remaining"),
    ])
    func figuresAreSpokenInWords(identifier: String, recorded: [String], remaining: String) {
        let region = Locale(identifier: identifier)
        let recording = Self.recordingAttributes.presentation(
            for: Self.runningRecording,
            isStale: false,
            locale: region
        )
        for figure in recorded {
            #expect(recording.accessibilityValue.words.contains(figure))
        }
        let following = Self.followingAttributes.presentation(
            for: HikeActivityAttributes.ContentState(distanceMeters: 6200, offRouteMeters: 8),
            isStale: false,
            locale: region
        )
        #expect(following.accessibilityValue.words.contains(remaining))
    }

    @Test("a running clock goes on counting for VoiceOver, and a still one is said with what it counts")
    func clockIsSpokenAsDrawn() throws {
        var walking = HikeActivityAttributes.ContentState(distanceMeters: 6200, offRouteMeters: 8)
        walking.coveredFractionComplete = 0.5
        walking.elapsedSeconds = 3600
        for (attributes, running) in [
            (Self.recordingAttributes, Self.runningRecording), (Self.followingAttributes, walking),
        ] {
            let spoken = attributes.presentation(for: running, isStale: false, locale: Self.locale).accessibilityValue
            let live = try #require(spoken.live)
            #expect(live.start == running.timerStart)
            #expect(live.lead.hasSuffix(" hiked, Elapsed "))
            #expect(live.rest.hasPrefix(", "))

            for runState in [HikeActivityAttributes.ContentState.RunState.paused, .finished] {
                var still = running
                still.runState = runState
                let value = attributes.presentation(for: still, isStale: false, locale: Self.locale).accessibilityValue
                #expect(value.live == nil)
                #expect(value.words == spoken.words)
                #expect(value.words.contains(" hiked, Elapsed 1 hour, "))
            }
        }
    }

    /// Claiming 0% for a hiker who has merely lost the trail would be a
    /// confident wrong answer; the trail's own length is the honest one.
    @Test("losing the trail falls back to its length rather than claiming zero")
    func losingTheTrailFallsBackToItsLength() {
        let presentation = Self.followingAttributes.presentation(
            for: HikeActivityAttributes.ContentState(
                distanceMeters: 6200,
                elevationGainMeters: 540
            ),
            isStale: false,
            locale: Self.locale
        )
        #expect(presentation.progress == nil)
        #expect(presentation.statusLabel == "Off trail")
        #expect(presentation.symbolName == "exclamationmark.triangle.fill")
        #expect(presentation.primaryCaption == "Trail length")
        #expect(presentation.secondary == nil)
        #expect(presentation.accessibilityLabel.hasSuffix(", Off trail"))
    }

    /// A follow has no clock of its own: the trail may have been open for
    /// hours before the hiker set off.
    @Test("a followed trail never runs a clock")
    func followingNeverRunsAClock() {
        let presentation = Self.followingAttributes.presentation(
            for: HikeActivityAttributes.ContentState(
                distanceMeters: 100,
                offRouteMeters: 2
            ),
            isStale: false,
            locale: Self.locale
        )
        let remaining = WidgetFormat.length(meters: 9900, locale: Self.locale)
        #expect(presentation.secondary == .figure(value: remaining, caption: "Remaining"))
    }

    /// The numbers are formatted through the same functions the widget uses,
    /// which is what this compares against rather than a literal.
    @Test("the numbers are the widget's, not a second rounding of them")
    func numbersAreTheWidgets() {
        let presentation = Self.recordingAttributes.presentation(
            for: Self.runningRecording,
            isStale: false,
            locale: Self.locale
        )
        #expect(
            presentation.primaryValue
                == WidgetFormat.length(meters: 4200, locale: Self.locale)
        )
        #expect(
            presentation.metrics.first?.value
                == WidgetFormat.elevation(meters: 320, locale: Self.locale)
        )
    }

    @Test("the spoken phrase never contains an empty fragment")
    func spokenPhraseHasNoEmptyFragments() {
        let presentation = Self.recordingAttributes.presentation(
            for: HikeActivityAttributes.ContentState(distanceMeters: 0),
            isStale: false,
            locale: Self.locale
        )
        #expect(!presentation.accessibilityValue.words.contains(", ,"))
        #expect(!presentation.accessibilityValue.words.hasSuffix(", "))
    }

    /// Counted back from the update by the time already walked, so the clock
    /// reads the recording's own elapsed time and not the time since it began.
    @Test("a running clock takes the second slot outright")
    func runningClockTakesTheSecondSlot() {
        var running = Self.runningRecording
        running.updatedAt = Date(timeIntervalSince1970: 1_010_000)
        let presentation = Self.recordingAttributes.presentation(
            for: running,
            isStale: false,
            locale: Self.locale
        )
        #expect(presentation.secondary == .clock(since: Date(timeIntervalSince1970: 1_006_400)))
    }

    @Test("a stopped clock hands the second slot to the figure")
    func stoppedClockHandsOverTheSecondSlot() {
        var paused = Self.runningRecording
        paused.runState = .paused
        let presentation = Self.recordingAttributes.presentation(
            for: paused,
            isStale: false,
            locale: Self.locale
        )
        #expect(presentation.secondary == .figure(value: "1:00:00", caption: "Elapsed"))
    }

    /// Empty rather than dashed: a hiker who has lost the trail has no
    /// "remaining" that means anything, and an absent region collapses.
    @Test("nothing to say in the second slot leaves it empty")
    func nothingToSayLeavesTheSecondSlotEmpty() {
        let presentation = Self.followingAttributes.presentation(
            for: HikeActivityAttributes.ContentState(distanceMeters: 6200),
            isStale: false,
            locale: Self.locale
        )
        #expect(presentation.secondary == nil)
    }
}
