//
//  HikeActivityStaleTests.swift
//  OpenWidgetTests
//
//  What a Live Activity says once the system calls it stale: a walk under way
//  says since when it has not been updated and stops its clock there. A paused
//  or a finished panel is still true, and stays as it is.
//

@testable import OpenHikesShared
import SwiftUI
import Testing

@Suite("Stale hike activity")
@MainActor
struct HikeActivityStaleTests {
    private typealias State = HikeActivityAttributes.ContentState

    private static let locale = Locale(identifier: "en_GB")

    /// Twenty past two in the afternoon, wherever the suite runs.
    private static let updatedAt = Calendar.current.date(
        bySettingHour: 14, minute: 20, second: 0, of: Date(timeIntervalSince1970: 1_800_000_000)
    ) ?? .distantPast

    private static let recording = HikeActivityAttributes.recording(
        sessionID: UUID(),
        title: "Morning walk",
        tintHex: "#34C759",
        startedAt: updatedAt.addingTimeInterval(-2 * 3600)
    )

    private static let following = HikeActivityAttributes(
        subject: .following(hikeID: UUID()),
        title: "Thumsee Loop",
        tintHex: "#FF9500",
        startedAt: updatedAt.addingTimeInterval(-2 * 3600),
        routeDistanceMeters: 10_000
    )

    /// Started two hours before the update and paused for one of them.
    private static let running = State(
        distanceMeters: 4200,
        elevationGainMeters: 320,
        averageSpeedMetersPerSecond: 1.17,
        pointCount: 812,
        elapsedSeconds: 3600,
        updatedAt: updatedAt
    )

    private static let walking = State(
        distanceMeters: 6200,
        offRouteMeters: 4,
        coveredFractionComplete: 0.4,
        elapsedSeconds: 3600,
        updatedAt: updatedAt
    )

    private static func resting(_ state: State, _ runState: State.RunState) -> State {
        var state = state
        state.runState = runState
        return state
    }

    @Test("a stale recording says since when, and speaks it")
    func staleRecordingSaysSinceWhen() {
        let presentation = Self.recording.presentation(for: Self.running, isStale: true, locale: Self.locale)
        #expect(presentation.statusLabel == "Not updated since 14:20")
        #expect(presentation.accessibilityLabel == "Morning walk, Not updated since 14:20")
        #expect(presentation.symbolName == "clock.badge.exclamationmark.fill")
    }

    @Test("the time is written on the clock the hiker reads")
    func timeFollowsTheLocale() {
        let presentation = Self.recording.presentation(
            for: Self.running,
            isStale: true,
            locale: Locale(identifier: "en_US")
        )
        #expect(presentation.statusLabel == "Not updated since 2:20\u{202F}PM")
    }

    /// The view can be drawn again hours later, so the figure is what the
    /// ticking clock read at the update, pauses left out, and nothing of now.
    @Test("a stale clock stands where the ticking one was at the last update")
    func staleClockStandsAtTheUpdate() {
        let ticking = Self.recording.presentation(for: Self.running, isStale: false, locale: Self.locale)
        guard case .clock(let start) = ticking.secondary else {
            Issue.record("a running recording has no ticking clock")
            return
        }
        let atTheUpdate = WidgetFormat.duration(seconds: Self.updatedAt.timeIntervalSince(start))
        #expect(atTheUpdate == "1:00:00")

        let stale = Self.recording.presentation(for: Self.running, isStale: true, locale: Self.locale)
        #expect(stale.secondary == .figure(value: atTheUpdate, caption: "Elapsed"))
        #expect(stale.primaryValue == ticking.primaryValue)
        #expect(stale.metrics == ticking.metrics)
        #expect(stale.accessibilityValue == ticking.accessibilityValue)
    }

    @Test("a stale walk along a trail stops its clock and says since when")
    func staleWalkSaysSinceWhen() {
        let presentation = Self.following.presentation(for: Self.walking, isStale: true, locale: Self.locale)
        #expect(presentation.statusLabel == "Not updated since 14:20")
        #expect(presentation.accessibilityLabel == "Thumsee Loop, Not updated since 14:20")
        #expect(presentation.secondary == .figure(value: "1:00:00", caption: "Elapsed"))
        #expect(presentation.progress == 0.4)
    }

    /// A trail followed with no walk along it has no clock to stop.
    @Test("a stale follow keeps the distance left and says since when")
    func staleFollowKeepsTheDistanceLeft() {
        let state = State(distanceMeters: 6200, offRouteMeters: 4, updatedAt: Self.updatedAt)
        let fresh = Self.following.presentation(for: state, isStale: false, locale: Self.locale)
        let stale = Self.following.presentation(for: state, isStale: true, locale: Self.locale)
        #expect(fresh.statusLabel == nil)
        #expect(stale.statusLabel == "Not updated since 14:20")
        #expect(stale.secondary == fresh.secondary)
    }

    /// Where the hiker was at the last update is no claim about now.
    @Test("a stale panel that was off the trail says it is stale", arguments: [0.4, nil])
    func staleOutranksOffTrail(covered: Double?) {
        let state = State(distanceMeters: 6200, coveredFractionComplete: covered, updatedAt: Self.updatedAt)
        let fresh = Self.following.presentation(for: state, isStale: false, locale: Self.locale)
        let stale = Self.following.presentation(for: state, isStale: true, locale: Self.locale)
        #expect(fresh.statusLabel == "Off trail")
        #expect(stale.statusLabel == "Not updated since 14:20")
        #expect(stale.symbolName == "clock.badge.exclamationmark.fill")
    }

    /// A long pause sends no updates, and goes stale with everything on it true.
    @Test("a paused or a finished panel is the same once it is stale", arguments: [
        (State.RunState.paused, "Paused"), (.finished, "Finished"),
    ])
    func restingPanelsStayAsTheyAre(runState: HikeActivityAttributes.ContentState.RunState, label: String) {
        let panels = [
            (Self.recording, Self.resting(Self.running, runState)),
            (Self.following, Self.resting(Self.walking, runState)),
        ]
        for (attributes, state) in panels {
            let stale = attributes.presentation(for: state, isStale: true, locale: Self.locale)
            #expect(stale.statusLabel == label)
            #expect(stale.secondary == .figure(value: "1:00:00", caption: "Elapsed"))
            #expect(stale == attributes.presentation(for: state, isStale: false, locale: Self.locale))
        }
    }

    /// The Smart Stack's cell, a recording's banner beside its buttons, and a
    /// banner with none.
    private static let headerWidths: [CGFloat] = [140, 215, 319]

    private static func headerHeight(
        of presentation: HikeActivityPresentation,
        width: CGFloat,
        typeSize: DynamicTypeSize
    ) throws -> CGFloat {
        let header = HikeActivityHeader(presentation: presentation, tint: .green)
            .frame(width: width)
            .environment(\.dynamicTypeSize, typeSize)
        return try #require(ImageRenderer(content: header).uiImage).size.height
    }

    /// Beside a title the sentence broke into a column of words, taller than all
    /// the figures under it.
    @Test("a stale status stays on the header's one line, in a long language too", arguments: [
        "Nicht aktualisiert seit 23:48", "Χωρίς ενημέρωση από τις 11:48 μμ", "Not updated since 11:48 PM",
    ], [DynamicTypeSize.large, .xxxLarge])
    func staleStatusKeepsToOneLine(status: String, typeSize: DynamicTypeSize) throws {
        let fresh = Self.recording.presentation(for: Self.running, isStale: false, locale: Self.locale)
        var stale = Self.recording.presentation(for: Self.running, isStale: true, locale: Self.locale)
        stale.title = "Morning walk around the lake"
        stale.statusLabel = status
        for width in Self.headerWidths {
            let line = try Self.headerHeight(of: fresh, width: width, typeSize: typeSize)
            let height = try Self.headerHeight(of: stale, width: width, typeSize: typeSize)
            // The capsule and the glyphs differ by a few points; a second line is
            // ten or more.
            #expect(height < line + 6, "\(height) against \(line) in \(width)")
        }
    }
}
