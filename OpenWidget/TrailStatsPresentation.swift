//
//  TrailStatsPresentation.swift
//  OpenWidget
//
//  What the Trail Stats widget says, worked out once per timeline entry.
//
//  The widget has three subjects, and each answers the same slots with its
//  own figures, so one layout draws all three:
//
//  | Slot      | A walk under way          | A trail nobody is on | A recording        |
//  |-----------|---------------------------|----------------------|--------------------|
//  | Heading   | time left                 | length               | the clock          |
//  | Under it  | distance left, arrival    | climb and descent    | distance and speed |
//  | Bar       | how much is hiked         | none                 | none               |
//  | Lines     | climb ahead, heights      | heights              | climb so far       |
//  | Grid      | six figures               | high and low point   | its four figures   |
//
//  The medium size draws the lines and the large one the grid, which says
//  the same things with room for more. A recording has no bar for the reason
//  the Trail widget gives it none: it has no length to be a fraction of. It
//  has no profile either, so its grid is everything it measures, and the
//  large size draws the grid in place of the line under the heading.
//
//  **The time left stands still between two writes, and the arrival does
//  not need to move.** WidgetKit redraws this far less often than a walk
//  publishes, so the heading can be minutes old. The clock time beside it is
//  what stays true meanwhile (see `SharedTrailSnapshot.arrival`), and it is
//  dropped once it is behind the entry's own date, when it would be a time
//  the hiker has already missed. The timeline holds an entry dated at the
//  arrival for that (`TrailWidgetProvider.timeline(from:)`), so it goes on
//  time with no reload.
//
//  **A recording's clock runs through a pause.** It is the session's clock,
//  the one the app's recording bar ticks, which a pause does not stop: the
//  app publishes that figure again while paused, and a heading standing
//  still would jump at each write. The glyph before the title says the
//  recording is paused.
//
//  A value and not a view, for the reason `HikeActivityPresentation` is one:
//  the words are the widget, and a suite can read them without rendering.
//

import Foundation
import OpenHikesShared

nonisolated struct TrailStatsPresentation: Equatable {
    /// The glyph before the title, for what would otherwise take a line of
    /// words: a recording that is running, and anything that is paused.
    enum StateGlyph: Equatable {
        case paused
        case recording
    }

    /// The figure the widget leads with.
    enum Heading: Equatable {
        /// A clock the system ticks on from `start`, costing no reload.
        case clock(start: Date)
        case text(String)
    }

    /// One line of the medium size: a glyph and its words.
    struct Line: Equatable, Identifiable {
        let symbolName: String
        let text: String

        var id: String { symbolName + text }
    }

    /// How much of the trail is done, as the bar and the figure under it.
    struct Progress: Equatable {
        let fraction: Double
        let percent: String
    }

    let title: String
    let stateGlyph: StateGlyph?
    let heading: Heading
    /// Under the heading, in words. Empty where ``chips`` says it instead.
    let detail: String?
    /// Under the heading, as glyphs and figures: a trail's climb and
    /// descent, which need no words.
    let chips: [TrailWidgetMetric]
    let progress: Progress?
    let lines: [Line]
    let grid: [TrailWidgetMetric]
    let profile: TrailStatsProfile?
    /// Whether ``grid`` says what ``detail`` says. A size that draws the
    /// grid then leaves the detail out, and so does its speech.
    let gridRepeatsDetail: Bool
    /// What VoiceOver hears in place of the heading and the bar. A
    /// recording's clock goes on counting there as it does on screen.
    private let spokenLead: [WidgetSpokenValue.Part]
    /// What VoiceOver hears for ``detail`` where ``spokenLead`` has not
    /// already said it.
    private let spokenDetail: [String]
}

// MARK: - A trail

nonisolated extension TrailStatsPresentation {
    /// - Parameter now: the entry's date, which an arrival has to be after
    ///   to be worth stating.
    init(trail snapshot: SharedTrailSnapshot, now: Date, locale: Locale = .current) {
        let length = WidgetFormat.length(meters: snapshot.totalDistanceMeters, locale: locale)
        title = snapshot.title
        grid = snapshot.statsGrid(locale: locale)
        profile = snapshot.statsProfile
        gridRepeatsDetail = false
        spokenDetail = []

        guard snapshot.isUnderWay else {
            stateGlyph = nil
            heading = .text(length)
            detail = nil
            chips = [
                TrailWidgetMetric.ascent(meters: snapshot.elevationGainMeters, locale: locale),
                TrailWidgetMetric.descent(meters: snapshot.elevationLossMeters, locale: locale),
            ].compactMap(\.self)
            progress = nil
            lines = [Self.heightsLine(snapshot, locale: locale)].compactMap(\.self)
            spokenLead = [.words(String(localized: "\(length) long"))]
            return
        }

        let walk = snapshot.walk
        let remaining = snapshot.remainingDistanceMeters.map { WidgetFormat.length(meters: $0, locale: locale) }
        // An estimate goes with the arrival it gives: once that has come,
        // the heading is the distance left (`secondsLeft(asOf:)`).
        let timeLeft = TrailWidgetMetric.timeLeft(seconds: snapshot.secondsLeft(asOf: now))?.value
        let arrival = snapshot.arrival.flatMap { $0 > now ? WalkWords.arrival($0, locale: locale) : nil }
        let headingText = Self.walkHeading(walk: walk, timeLeft: timeLeft, remaining: remaining, length: length)

        stateGlyph = walk?.state == .paused ? .paused : nil
        heading = .text(headingText)
        // The distance stands under a time, and is the heading without one.
        let detailText = Self.joined([timeLeft == nil ? nil : remaining, arrival])
            ?? String(localized: "\(length) long")
        detail = detailText
        chips = []
        progress = snapshot.progressFraction.map { fraction in
            Progress(fraction: fraction, percent: WidgetFormat.percent(fraction, locale: locale))
        }
        lines = [
            Self.climbAheadLine(snapshot, locale: locale),
            Self.heightsLine(snapshot, locale: locale),
        ].compactMap(\.self)
        spokenLead = [
            walk?.state == .paused ? String(localized: "Paused") : nil,
            headingText,
            detailText,
            snapshot.progressFraction.map { Self.spokenPercentage($0, walking: walk != nil) },
        ].compactMap { $0.map { .words($0) } }
    }

    /// The time left, then the distance left, then the trail's length: the
    /// first of them there is anything to say for. A finished walk says so.
    private static func walkHeading(
        walk: SharedTrailSnapshot.Walk?,
        timeLeft: String?,
        remaining: String?,
        length: String
    ) -> String {
        if walk?.state == .finished { return WalkWords.finished }
        if let left = timeLeft ?? remaining { return WalkWords.left(left) }
        return length
    }

    /// What is still to climb, or the route's whole climb where the walk
    /// cannot say: a plain follow has no way ahead to measure.
    ///
    /// A walk that measured the way ahead and found no climb on it has no
    /// line at all. The route's whole climb in this place would read as
    /// what is left, on the descent from the top of it.
    private static func climbAheadLine(_ snapshot: SharedTrailSnapshot, locale: Locale) -> Line? {
        if let left = snapshot.walk?.ascentLeftMeters {
            return TrailWidgetMetric.ascentLeft(meters: left, locale: locale).map { ahead in
                Line(
                    symbolName: ahead.symbolName,
                    text: String(localized: "stats.ascentLeft", defaultValue: "\(ahead.value) still to climb")
                )
            }
        }
        return TrailWidgetMetric.ascent(meters: snapshot.elevationGainMeters, locale: locale).map { climb in
            Line(symbolName: climb.symbolName, text: climb.accessibilityPhrase)
        }
    }

    /// The height the hiker is at and the highest the trail reaches, or the
    /// two heights the trail runs between where no fix says the first.
    ///
    /// Each is one sentence in the catalog, and not two halves joined here,
    /// because a translation orders the words of a line as a whole.
    private static func heightsLine(_ snapshot: SharedTrailSnapshot, locale: Locale) -> Line? {
        guard let high = snapshot.elevationHighMeters.map({ WidgetFormat.elevation(meters: $0, locale: locale) })
        else { return nil }
        if let now = snapshot.liveFix?.elevationMeters.map({ WidgetFormat.elevation(meters: $0, locale: locale) }) {
            return Line(
                symbolName: Symbol.heights,
                text: String(localized: "stats.heightsNow", defaultValue: "\(now) now · top \(high)")
            )
        }
        guard let low = snapshot.elevationLowMeters.map({ WidgetFormat.elevation(meters: $0, locale: locale) })
        else { return nil }
        return Line(
            symbolName: Symbol.heights,
            text: String(localized: "stats.heights", defaultValue: "Lowest \(low) · top \(high)")
        )
    }

    /// "62 percent hiked", as the Live Activity says it: the whole number in
    /// words, because VoiceOver reads a bare "62%" as it pleases.
    private static func spokenPercentage(_ fraction: Double, walking: Bool) -> String {
        let value = String(WidgetFormat.wholePercent(fraction))
        if walking { return String(localized: "\(value) percent hiked") }
        return String(localized: "\(value) percent complete")
    }
}

// MARK: - A recording

nonisolated extension TrailStatsPresentation {
    init(recording snapshot: SharedRecordingSnapshot, locale: Locale = .current) {
        let distance = TrailWidgetMetric.distance(meters: snapshot.distanceMeters, locale: locale)
        let speed = TrailWidgetMetric.averageSpeed(
            metersPerSecond: snapshot.averageSpeedMetersPerSecond,
            locale: locale
        )
        let elapsed = WidgetFormat.duration(seconds: snapshot.recordedSeconds)

        title = snapshot.title
        stateGlyph = snapshot.isCapturingFixes ? .recording : .paused
        // The session's clock, which a pause does not stop: see the header.
        heading = .clock(start: snapshot.clockStart)
        detail = Self.joined([distance?.value, speed?.value])
        chips = []
        progress = nil
        lines = [
            TrailWidgetMetric.ascent(meters: snapshot.elevationGainMeters, locale: locale).map { climb in
                Line(
                    symbolName: climb.symbolName,
                    text: String(localized: "stats.climbed", defaultValue: "\(climb.value) climbed")
                )
            },
        ].compactMap(\.self)
        grid = snapshot.statsGrid(locale: locale)
        profile = nil
        gridRepeatsDetail = true
        spokenLead = [
            .clock(
                label: TrailWidgetMetric(kind: .elapsed, value: elapsed).spokenLabel,
                start: snapshot.clockStart,
                written: elapsed
            ),
        ]
        spokenDetail = [distance?.accessibilityPhrase, speed?.accessibilityPhrase].compactMap(\.self)
    }
}

// MARK: - Speech

nonisolated extension TrailStatsPresentation {
    /// Which of the two the size draws under its heading, and so which one
    /// is spoken: saying both would say the heights twice.
    enum Detail {
        case grid
        case lines
    }

    /// What the widget's one accessibility element says after its title: the
    /// heading, then the figures the size draws, then the temperature.
    func spokenValue(showing detail: Detail, weather: SharedWeatherReading?) -> WidgetSpokenValue {
        let figures: [String] = switch detail {
        case .grid: (gridRepeatsDetail ? [] : spokenDetail) + grid.map(\.accessibilityPhrase)
        case .lines: spokenDetail + lines.map(\.text)
        }
        let words = chips.map(\.accessibilityPhrase) + figures + [weather?.spoken()].compactMap(\.self)
        return WidgetSpokenValue(spokenLead + words.map { .words($0) })
    }

    /// The same as words alone, a recording's clock as it was written.
    func accessibilityValue(showing detail: Detail, weather: SharedWeatherReading?) -> String {
        spokenValue(showing: detail, weather: weather).words
    }

    /// The parts there are, with a dot between them, or `nil` for none.
    private static func joined(_ parts: [String?]) -> String? {
        let present = parts.compactMap(\.self)
        return present.isEmpty ? nil : present.joined(separator: " · ")
    }

    private enum Symbol {
        static let heights = "mountain.2.fill"
    }
}
