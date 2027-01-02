//
//  HikeActivityPresentation.swift
//  OpenWidget
//
//  What a Live Activity says: which figures lead, and the words.
//
//  The payload and the number formats are `OpenHikesShared`'s. The words are
//  here because this target's build is the one that extracts them into the
//  widget's catalog.
//

import Foundation
import OpenHikesShared

/// One Live Activity, for every surface that draws it.
nonisolated struct HikeActivityPresentation: Sendable, Equatable {
    var title: String
    /// Beside ``title``, and alone in the minimal Dynamic Island.
    var symbolName: String
    /// A few words about what is unusual, or `nil` for a walk that is simply
    /// under way: a label that is always there is one nobody reads.
    var statusLabel: String?
    var primaryValue: String
    var primaryCaption: String
    /// The second figure, or `nil` for an empty slot.
    var secondary: Secondary?
    var metrics: [TrailWidgetMetric]
    /// How much of the trail is done, `0...1`, or `nil` with nothing to measure
    /// against: every recording, and a follow with neither a walk nor a live
    /// fix.
    var progress: Double?
    var accessibilityLabel: String
    var accessibilityValue: WidgetSpokenValue

    enum Secondary: Sendable, Equatable {
        /// A running clock, which the system ticks. It cannot be told to stop, so
        /// a stopped one is a ``figure(value:caption:)``.
        case clock(since: Date)
        case figure(value: String, caption: String)
    }
}

nonisolated extension HikeActivityAttributes {
    /// The presentation for `state`.
    ///
    /// - Parameters:
    ///   - isStale: the system's word that no update has come in time, which every
    ///     surface passes on. It changes only what is said of a walk under way: a
    ///     long pause goes stale too, with everything on its panel still true.
    ///   - metricLimit: how many stat chips the surface has room for.
    func presentation(
        for state: ContentState,
        isStale: Bool,
        metricLimit: Int = 3,
        locale: Locale = .current
    ) -> HikeActivityPresentation {
        let isOutdated = isStale && state.runState == .running
        return switch subject {
        case .recording:
            recordingPresentation(
                for: state,
                isOutdated: isOutdated,
                metricLimit: metricLimit,
                locale: locale
            )
        case .following:
            followingPresentation(
                for: state,
                isOutdated: isOutdated,
                metricLimit: metricLimit,
                locale: locale
            )
        }
    }

    /// A recording leads with how far and how long it has been. It has no
    /// progress bar, because nothing knows how far it will go.
    private func recordingPresentation(
        for state: ContentState,
        isOutdated: Bool,
        metricLimit: Int,
        locale: Locale
    ) -> HikeActivityPresentation {
        let metrics = TrailWidgetMetric.band(
            [
                TrailWidgetMetric.ascent(
                    meters: state.elevationGainMeters,
                    locale: locale
                ),
                TrailWidgetMetric.averageSpeed(
                    metersPerSecond: state.averageSpeedMetersPerSecond,
                    locale: locale
                ),
                TrailWidgetMetric.points(state.pointCount, locale: locale),
            ],
            limit: metricLimit
        )
        let distance = WidgetFormat.length(
            meters: state.distanceMeters,
            locale: locale
        )
        let spokenDistance = WidgetFormat.length(meters: state.distanceMeters, locale: locale, width: .wide)
        let elapsed = Self.elapsed(state, locale: locale)
        let clockStart = state.isTicking && !isOutdated ? state.timerStart : nil
        let status = isOutdated
            ? Self.outdatedStatus(since: state.updatedAt, locale: locale)
            : Self.recordingStatus(for: state.runState)
        return HikeActivityPresentation(
            title: title,
            symbolName: status.symbolName,
            statusLabel: status.label,
            primaryValue: distance,
            primaryCaption: String(localized: "Distance"),
            secondary: Self.drawnClock(elapsed, since: clockStart),
            metrics: metrics,
            progress: nil,
            accessibilityLabel: status.label.map { "\(title), \($0)" }
                ?? title,
            accessibilityValue: Self.spoken(
                [
                    .words(String(localized: "\(spokenDistance) hiked")),
                    Self.spokenClock(elapsed, since: clockStart),
                ],
                metrics: metrics
            )
        )
    }

    /// The glyph and the words for a walk whose updates have stopped, since when.
    /// Not "stopped": the recording may well go on without the app.
    ///
    /// The time alone, with no day: the system keeps an activity for twelve hours
    /// at the most, so it can only mean the last time the clock read that.
    private static func outdatedStatus(
        since updatedAt: Date,
        locale: Locale
    ) -> (symbolName: String, label: String?) {
        let time = WalkWords.clockTime(updatedAt, locale: locale)
        return ("clock.badge.exclamationmark.fill", String(localized: "Not updated since \(time)"))
    }

    /// The glyph and the word for what a recording is doing. No word for a running
    /// one (``HikeActivityPresentation/statusLabel``).
    private static func recordingStatus(
        for runState: ContentState.RunState
    ) -> (symbolName: String, label: String?) {
        switch runState {
        case .running: ("figure.hiking", nil)
        case .paused: ("pause.circle.fill", String(localized: "Paused"))
        case .finished: ("checkmark.circle.fill", String(localized: "Finished"))
        }
    }

    /// A followed trail leads with the percentage and what is left, and falls back
    /// to the trail's length when there is no usable fix, rather than claim 0%.
    ///
    /// With a walk under way the percentage is coverage and not position, so it is
    /// captioned *Hiked*. The walk's clock takes the second slot, and the distance
    /// left moves into the chips. Paused and Finished come before *Off trail*,
    /// because they are true wherever the hiker stands, and so does a walk whose
    /// updates have stopped, because nobody knows any longer where that is.
    private func followingPresentation(
        for state: ContentState,
        isOutdated: Bool,
        metricLimit: Int,
        locale: Locale
    ) -> HikeActivityPresentation {
        let walk = WalkFigures(attributes: self, state: state, locale: locale)
        let metrics = TrailWidgetMetric.band(
            [
                walk.remainingMetric,
                walk.timeLeftMetric,
                TrailWidgetMetric.currentElevation(
                    meters: state.currentElevationMeters,
                    locale: locale
                ),
                TrailWidgetMetric.ascent(
                    meters: state.elevationGainMeters,
                    locale: locale
                ),
            ],
            limit: metricLimit
        )
        let progress = walk.coveredFraction ?? fractionComplete(for: state)
        let elapsed = Self.elapsed(state, locale: locale)
        let clockStart = state.isTicking && !isOutdated ? state.timerStart : nil
        let isOnRoute = state.offRouteMeters != nil
        let status = isOutdated
            ? Self.outdatedStatus(since: state.updatedAt, locale: locale)
            : Self.followingStatus(
                runState: walk.isWalking ? state.runState : nil,
                isOnRoute: isOnRoute
            )
        let totalMeters = routeDistanceMeters ?? 0
        let total = WidgetFormat.length(meters: totalMeters, locale: locale)
        let spokenTotal = WidgetFormat.length(meters: totalMeters, locale: locale, width: .wide)
        let percentage = progress.map { WidgetFormat.percent($0, locale: locale) }
        let secondary = walk.isWalking
            ? Self.drawnClock(elapsed, since: clockStart)
            : walk.remaining.map { .figure(value: $0.value, caption: String(localized: "Remaining")) }
        return HikeActivityPresentation(
            title: title,
            symbolName: status.symbolName,
            statusLabel: status.label,
            primaryValue: percentage ?? total,
            primaryCaption: walk.isWalking
                ? String(localized: "Hiked")
                : (progress == nil ? String(localized: "Trail length") : String(localized: "Complete")),
            secondary: secondary,
            metrics: metrics,
            progress: progress,
            accessibilityLabel: status.label.map { "\(title), \($0)" }
                ?? title,
            accessibilityValue: Self.spoken(
                [
                    .words(
                        progress.map { WalkWords.percentage($0, walking: walk.isWalking) }
                            ?? String(localized: "\(spokenTotal) long")
                    ),
                    walk.isWalking
                        ? Self.spokenClock(elapsed, since: clockStart)
                        : walk.remaining.map { .words(String(localized: "\($0.spokenValue) remaining")) },
                ],
                metrics: metrics
            )
        )
    }

    /// The figures a walk contributes, or their absence for a plain follow. The
    /// distance left is formatted once, for the chip or for the second slot.
    private struct WalkFigures {
        let coveredFraction: Double?
        let remaining: TrailWidgetMetric?

        var isWalking: Bool { coveredFraction != nil }

        var remainingMetric: TrailWidgetMetric? { isWalking ? remaining : nil }

        /// Beside the distance left, ahead of the height chips.
        let timeLeftMetric: TrailWidgetMetric?

        init(attributes: HikeActivityAttributes, state: ContentState, locale: Locale) {
            timeLeftMetric = state.coveredFractionComplete == nil
                ? nil
                : TrailWidgetMetric.timeLeft(seconds: state.secondsLeft)
            coveredFraction = state.coveredFractionComplete
            remaining = attributes.remainingDistanceMeters(for: state).map { meters in
                TrailWidgetMetric(kind: .remaining, lengthMeters: meters, locale: locale)
            }
        }
    }

    /// The glyph and the word for a followed trail: what the walk is doing, and
    /// otherwise only whether the hiker is on the trail.
    private static func followingStatus(
        runState: ContentState.RunState?,
        isOnRoute: Bool
    ) -> (symbolName: String, label: String?) {
        switch runState {
        case .paused: return ("pause.circle.fill", String(localized: "Paused"))
        case .finished: return ("checkmark.circle.fill", String(localized: "Finished"))
        case .running, nil:
            return isOnRoute
                ? ("figure.hiking", nil)
                : ("exclamationmark.triangle.fill", String(localized: "Off trail"))
        }
    }

    private static func elapsed(_ state: ContentState, locale: Locale) -> TrailWidgetMetric {
        TrailWidgetMetric(
            kind: .elapsed,
            value: WidgetFormat.duration(seconds: state.elapsedSeconds),
            spokenValue: WidgetFormat.spokenDuration(seconds: state.elapsedSeconds, locale: locale)
        )
    }

    /// The clock, counting from `start`, or standing still without one.
    private static func drawnClock(
        _ elapsed: TrailWidgetMetric,
        since start: Date?
    ) -> HikeActivityPresentation.Secondary {
        start.map { .clock(since: $0) } ?? .figure(value: elapsed.value, caption: elapsed.spokenLabel)
    }

    /// ``drawnClock(_:since:)``, for VoiceOver.
    private static func spokenClock(_ elapsed: TrailWidgetMetric, since start: Date?) -> WidgetSpokenValue.Part {
        start.map { .clock(label: elapsed.spokenLabel, start: $0, written: elapsed.spokenValue) }
            ?? .words(elapsed.accessibilityPhrase)
    }

    /// The figures and the chips as the one phrase VoiceOver reads.
    private static func spoken(
        _ parts: [WidgetSpokenValue.Part?],
        metrics: [TrailWidgetMetric]
    ) -> WidgetSpokenValue {
        WidgetSpokenValue(parts + metrics.map { .words($0.accessibilityPhrase) })
    }
}
