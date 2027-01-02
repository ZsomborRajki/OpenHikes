//
//  TrailStatsPresentation.swift
//  OpenWidget
//
//  What the Trail Stats widget says. The medium size draws the lines and the
//  large one the grid.
//
//  | Slot     | A walk under way       | A trail nobody is on | A recording        |
//  |----------|------------------------|----------------------|--------------------|
//  | Heading  | time left              | length               | the clock          |
//  | Under it | distance left, arrival | climb and descent    | distance and speed |
//  | Bar      | how much is hiked      | none                 | none               |
//  | Lines    | climb ahead, heights   | heights              | climb so far       |
//  | Grid     | six figures            | high and low point   | its four figures   |
//
//  A walk that knows nothing of the way ahead (off the trail, or with a position
//  too old) is drawn as a trail nobody is on, with its bar and what it has hiked.
//
//  **The time left stands still between two writes; the arrival stays true**, and
//  is dropped once it is behind the entry's own date, for which the timeline holds
//  an entry (`TrailWidgetProvider.timeline(from:)`).
//
//  **A recording's clock runs through a pause.** It is the session's, published
//  again while paused, so a heading standing still would jump at each write.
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
        /// ``text`` as VoiceOver is given it, with its units in words.
        let spokenText: String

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
    /// already said it. Spoken with the lines alone: a recording's grid
    /// repeats it (``gridRepeatsDetail``).
    private let spokenDetail: [String]
}

// MARK: - A trail

nonisolated extension TrailStatsPresentation {
    /// - Parameter now: the entry's date, which an arrival has to be after
    ///   to be worth stating.
    init(trail snapshot: SharedTrailSnapshot, now: Date, locale: Locale = .current) {
        title = snapshot.title
        grid = snapshot.statsGrid(locale: locale)
        profile = snapshot.statsProfile
        progress = snapshot.progressFraction.map { fraction in
            Progress(fraction: fraction, percent: WidgetFormat.percent(fraction, locale: locale))
        }
        gridRepeatsDetail = false
        spokenDetail = []

        guard snapshot.knowsWayAhead else {
            stateGlyph = nil
            heading = .text(WidgetFormat.length(meters: snapshot.totalDistanceMeters, locale: locale))
            detail = nil
            chips = [
                TrailWidgetMetric.ascent(meters: snapshot.elevationGainMeters, locale: locale),
                TrailWidgetMetric.descent(meters: snapshot.elevationLossMeters, locale: locale),
            ].compactMap(\.self)
            lines = [Self.heightsLine(snapshot, locale: locale)].compactMap(\.self)
            let length = WidgetFormat.length(meters: snapshot.totalDistanceMeters, locale: locale, width: .wide)
            spokenLead = [.words(String(localized: "\(length) long"))]
                + (snapshot.walk.map { [.words(WalkWords.percentage($0.coveredFraction, walking: true))] } ?? [])
            return
        }

        let walk = snapshot.walk
        // An estimate goes with the arrival it gives: once that has come,
        // the heading is the distance left (`secondsLeft(asOf:)`).
        let timeLeft = TrailWidgetMetric.timeLeft(seconds: snapshot.secondsLeft(asOf: now))
        let arrival = snapshot.arrival.flatMap { $0 > now ? WalkWords.arrival($0, locale: locale) : nil }
        let drawn = Self.walkLead(snapshot, timeLeft: timeLeft?.value, arrival: arrival, locale: locale)
        let spoken = Self.walkLead(
            snapshot,
            timeLeft: timeLeft?.spokenValue,
            arrival: arrival,
            locale: locale,
            width: .wide
        )

        stateGlyph = walk?.state == .paused ? .paused : nil
        heading = .text(drawn.heading)
        detail = drawn.detail
        chips = []
        lines = [
            Self.climbAheadLine(snapshot, locale: locale),
            Self.heightsLine(snapshot, locale: locale),
        ].compactMap(\.self)
        spokenLead = [
            walk?.state == .paused ? String(localized: "Paused") : nil,
            spoken.heading,
            spoken.detail,
            snapshot.progressFraction.map { WalkWords.percentage($0, walking: walk != nil) },
        ].compactMap { $0.map { .words($0) } }
    }

    /// What a walk leads with, and what stands under it.
    ///
    /// The heading is the time left, then the distance left, then the trail's
    /// length: the first of them there is anything to say for. The distance stands
    /// under a time, and is the heading without one.
    ///
    /// - Parameters:
    ///   - timeLeft: in words for VoiceOver.
    ///   - width: `.wide` for VoiceOver.
    private static func walkLead(
        _ snapshot: SharedTrailSnapshot,
        timeLeft: String?,
        arrival: String?,
        locale: Locale,
        width: LengthWidth = .abbreviated
    ) -> (heading: String, detail: String) {
        let length = WidgetFormat.length(meters: snapshot.totalDistanceMeters, locale: locale, width: width)
        let remaining = snapshot.remainingDistanceMeters.map { meters in
            WidgetFormat.length(meters: meters, locale: locale, width: width)
        }
        return (
            heading: (timeLeft ?? remaining).map { WalkWords.left($0) } ?? length,
            detail: joined([timeLeft == nil ? nil : remaining, arrival]) ?? String(localized: "\(length) long")
        )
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
                    text: stillToClimb(ahead.value),
                    spokenText: stillToClimb(ahead.spokenValue)
                )
            }
        }
        return TrailWidgetMetric.ascent(meters: snapshot.elevationGainMeters, locale: locale).map { climb in
            Line(
                symbolName: climb.symbolName,
                text: "\(climb.spokenLabel) \(climb.value)",
                spokenText: climb.accessibilityPhrase
            )
        }
    }

    private static func stillToClimb(_ height: String) -> String {
        String(localized: "stats.ascentLeft", defaultValue: "\(height) still to climb")
    }

    /// The height the hiker is at and the highest the trail reaches, or the
    /// two heights the trail runs between where no fix says the first.
    ///
    /// Each is one sentence in the catalog, and not two halves joined here,
    /// because a translation orders the words of a line as a whole.
    private static func heightsLine(_ snapshot: SharedTrailSnapshot, locale: Locale) -> Line? {
        guard let text = heights(snapshot, locale: locale, width: .abbreviated),
              let spokenText = heights(snapshot, locale: locale, width: .wide) else { return nil }
        return Line(symbolName: Symbol.heights, text: text, spokenText: spokenText)
    }

    private static func heights(_ snapshot: SharedTrailSnapshot, locale: Locale, width: LengthWidth) -> String? {
        func written(_ meters: Double?) -> String? {
            meters.map { WidgetFormat.elevation(meters: $0, locale: locale, width: width) }
        }
        guard let high = written(snapshot.elevationHighMeters) else { return nil }
        if let now = written(snapshot.liveFix?.elevationMeters) {
            return String(localized: "stats.heightsNow", defaultValue: "\(now) now · top \(high)")
        }
        guard let low = written(snapshot.elevationLowMeters) else { return nil }
        return String(localized: "stats.heights", defaultValue: "Lowest \(low) · top \(high)")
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
                    text: Self.climbed(climb.value),
                    spokenText: Self.climbed(climb.spokenValue)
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

    private static func climbed(_ height: String) -> String {
        String(localized: "stats.climbed", defaultValue: "\(height) climbed")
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
        case .grid: grid.map(\.accessibilityPhrase)
        case .lines: spokenDetail + lines.map(\.spokenText)
        }
        let words = chips.map(\.accessibilityPhrase) + figures + [weather?.spoken()].compactMap(\.self)
        return WidgetSpokenValue(spokenLead + words.map { .words($0) })
    }

    /// The parts there are, with a dot between them, or `nil` for none.
    private static func joined(_ parts: [String?]) -> String? {
        let present = parts.compactMap(\.self)
        return present.isEmpty ? nil : present.joined(separator: " · ")
    }

    private typealias LengthWidth = Measurement<UnitLength>.FormatStyle.UnitWidth

    private enum Symbol {
        static let heights = "mountain.2.fill"
    }
}
