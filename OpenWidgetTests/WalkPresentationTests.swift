//
//  WalkPresentationTests.swift
//  OpenWidgetTests
//
//  What a followed trail's Live Activity says once a walk is under way along
//  it — and that a plain follow, with no walk, still says what it always did.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Walk presentation")
struct WalkPresentationTests {
    private static let locale = Locale(identifier: "en_GB")
    private static let attributes = HikeActivityAttributes(
        subject: .following(hikeID: UUID()),
        title: "Thumsee Loop",
        tintHex: "#34C759",
        routeDistanceMeters: 10_000
    )

    /// On the return leg of an out-and-back: position says 62%, coverage says
    /// half. The panel has to show the half, and say which it is showing.
    private static let walking = HikeActivityAttributes.ContentState(
        distanceMeters: 6200,
        offRouteMeters: 4,
        coveredFractionComplete: 0.5,
        runState: .running,
        elapsedSeconds: 2700
    )

    private static func presentation(
        _ state: HikeActivityAttributes.ContentState
    ) -> HikeActivityPresentation {
        attributes.presentation(for: state, isStale: false, locale: locale)
    }

    /// A follow without a walk is exactly what it was before walks existed:
    /// position, captioned *Complete*, no clock and the distance left beside
    /// it.
    @Test("a plain follow keeps its position, its caption and no clock")
    func plainFollowIsUnchanged() {
        let plain = Self.presentation(.init(distanceMeters: 6200, offRouteMeters: 4))
        #expect(plain.primaryValue == "62%")
        #expect(plain.primaryCaption == "Complete")
        let remaining = WidgetFormat.length(meters: 3800, locale: Self.locale)
        #expect(plain.secondary == .figure(value: remaining, caption: "Remaining"))
        #expect(plain.statusLabel == nil)
        #expect(!plain.metrics.contains { $0.kind == .remaining })
        #expect(plain.accessibilityValue.words.contains("percent complete"))
    }

    @Test("a running walk shows coverage, says hiked, and ticks its clock")
    func runningWalkShowsCoverageAndTicks() {
        let presentation = Self.presentation(Self.walking)
        #expect(presentation.primaryValue == "50%")
        #expect(presentation.primaryCaption == "Hiked")
        #expect(presentation.progress == 0.5)
        #expect(
            presentation.secondary == .clock(since: Self.walking.timerStart),
            "the live timer takes the second slot"
        )
        #expect(presentation.statusLabel == nil)
        #expect(
            presentation.metrics.first?.kind == .remaining,
            "the distance left moves into the chips so the clock does not cost it"
        )
        #expect(presentation.accessibilityValue.words.contains("50 percent hiked"))
    }

    /// How long the rest takes sits beside how far it is, ahead of the height
    /// chips, written the way a planned route writes a time.
    @Test("a walk with a time left shows it beside the distance left")
    func timeLeftFollowsTheDistanceLeft() {
        var state = Self.walking
        state.secondsLeft = 70 * 60
        let presentation = Self.presentation(state)
        let kinds = presentation.metrics.map(\.kind)
        #expect(Array(kinds.prefix(2)) == [.remaining, .timeLeft])
        let timeLeft = presentation.metrics.first { $0.kind == .timeLeft }
        #expect(timeLeft?.value == WidgetFormat.timeLeft(seconds: 70 * 60))
        let spoken = "Time left \(WidgetFormat.timeLeft(seconds: 70 * 60, width: .wide))"
        #expect(presentation.accessibilityValue.words.contains(spoken))
    }

    /// The chip beside the time left says the distance that time is for: the
    /// walk's own, to the end it is going for, and not the position's to the
    /// trail's stored end — 6.2 km back, not 3.8 km on (#1304).
    @Test("a walk's distance left is the one its time left is for")
    func distanceLeftIsTheWalks() {
        var state = Self.walking
        state.secondsLeft = 70 * 60
        state.metersLeft = 6200
        let presentation = Self.presentation(state)
        let remaining = presentation.metrics.first { $0.kind == .remaining }
        #expect(remaining?.value == WidgetFormat.length(meters: 6200, locale: Self.locale))
    }

    /// The app had nothing honest to say, or no walk is under way: no chip.
    @Test("no time left, or no walk, draws no chip")
    func noTimeLeftNoChip() {
        #expect(!Self.presentation(Self.walking).metrics.contains { $0.kind == .timeLeft })
        let plain = HikeActivityAttributes.ContentState(distanceMeters: 6200, offRouteMeters: 4, secondsLeft: 600)
        #expect(!Self.presentation(plain).metrics.contains { $0.kind == .timeLeft })
    }

    @Test("a time left is rounded up to the minute and never zero")
    func timeLeftIsPlannedStyle() {
        #expect(WidgetFormat.timeLeft(seconds: 1) == WidgetFormat.timeLeft(seconds: 60))
        #expect(WidgetFormat.timeLeft(seconds: 61) == WidgetFormat.timeLeft(seconds: 120))
    }

    /// Pausing has to reach the panel as a word and as a stopped clock — a
    /// `Text(timerInterval:)` cannot be told to stop once drawn.
    @Test("a paused walk says paused and freezes its clock")
    func pausedWalkFreezesTheClock() {
        var paused = Self.walking
        paused.runState = .paused
        let presentation = Self.presentation(paused)
        #expect(presentation.secondary == .figure(value: "0:45:00", caption: "Elapsed"))
        #expect(presentation.statusLabel == "Paused")
        #expect(presentation.symbolName == "pause.circle.fill")
        #expect(presentation.accessibilityLabel.hasSuffix(", Paused"))
    }

    /// The card an ended walk leaves behind for a few minutes.
    @Test("a finished walk says finished with its final coverage")
    func finishedWalkSaysFinished() {
        var finished = Self.walking
        finished.runState = .finished
        let presentation = Self.presentation(finished)
        #expect(presentation.secondary == .figure(value: "0:45:00", caption: "Elapsed"))
        #expect(presentation.statusLabel == "Finished")
        #expect(presentation.symbolName == "checkmark.circle.fill")
        #expect(presentation.primaryValue == "50%")
        #expect(presentation.primaryCaption == "Hiked")
    }

    /// Standing still off the trail while paused is still paused: the walk's
    /// own state is the more useful word, and the position is withheld
    /// rather than described.
    @Test("paused outranks off trail for the status word")
    func pausedOutranksOffTrail() {
        var paused = Self.walking
        paused.runState = .paused
        paused.offRouteMeters = nil
        let presentation = Self.presentation(paused)
        #expect(presentation.statusLabel == "Paused")
        #expect(presentation.progress == 0.5, "coverage does not need a fix to be reported")
        #expect(!presentation.metrics.contains { $0.kind == .remaining })
    }
}
