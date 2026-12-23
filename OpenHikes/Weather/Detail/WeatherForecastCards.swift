//
//  WeatherForecastCards.swift
//  OpenHikes
//
//  The two forecasts on the weather sheet: the next hours as a strip that
//  scrolls sideways, and the next days as rows, whose bars share one scale to
//  be compared by (``WeatherTemperatureSpan``).
//

import SwiftUI

// MARK: - The next hours

/// The next hours, one accessibility element for each.
struct WeatherHourlyCard: View {
    /// Between two hours. At a large text size it is the whole of the gap, a
    /// temperature then being wider than ``columnWidth``.
    private static let columnSpacing: CGFloat = 14
    private static let columnWidth: CGFloat = 46
    private static let rowSpacing: CGFloat = 8

    let hours: [WeatherHourSummary]
    let now: Date
    let clock: WeatherForecastClock

    var body: some View {
        WeatherCard("Next hours", systemImage: "clock", bleeds: true) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Self.columnSpacing) {
                    ForEach(hours) { hour in
                        column(hour)
                    }
                }
                .padding(.vertical, Self.rowSpacing / 2)
            }
            .contentMargins(.horizontal, WeatherCardMetrics.padding, for: .scrollContent)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("weather-detail-hourly")
        }
    }

    private func column(_ hour: WeatherHourSummary) -> some View {
        let label = label(for: hour)
        return VStack(spacing: Self.rowSpacing) {
            Text(verbatim: label)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
            WeatherGlyph(symbolName: hour.symbolName, precipitationChance: hour.precipitationChance)
            Text(WeatherReadingFormat.temperature(hour.temperature, width: .narrow))
                .font(.body.weight(.medium))
                .lineLimit(1)
                .fixedSize()
        }
        .frame(minWidth: Self.columnWidth)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Self.spoken(hour))
    }

    /// The hour's own time, or "Now" for the hour in progress.
    private func label(for hour: WeatherHourSummary) -> String {
        hour.isInProgress(asOf: now)
            ? String(localized: "Now", comment: "The first column of the hourly forecast, in place of the hour")
            : clock.hour(hour.date)
    }

    /// What one hour says aloud. The chance of rain is spoken only where the
    /// strip draws it.
    private static func spoken(_ hour: WeatherHourSummary) -> String {
        let temperature = WeatherReadingFormat.temperature(hour.temperature, width: .wide)
        guard let chance = WeatherReadingFormat.precipitationChance(hour.precipitationChance) else {
            return temperature
        }
        return String(localized: "\(temperature), \(chance) chance of precipitation")
    }
}

// MARK: - The next days

/// The week ahead. The caller works out which days are still to come and which
/// is today, because only it knows the moment the sheet is drawn at.
struct WeatherDailyCard: View {
    let days: [WeatherDaySummary]
    let today: WeatherDaySummary?
    /// The reading's temperature for today's bar, or `nil` when it was taken
    /// on another day.
    let current: Measurement<UnitTemperature>?
    let timeZone: TimeZone

    var body: some View {
        if let span = WeatherTemperatureSpan(days: days) {
            let gradient = Gradient(stops: WeatherTemperatureColor.stops(across: span).map { stop in
                Gradient.Stop(color: Color(stop.tint), location: stop.location)
            })
            WeatherCard("Next days", systemImage: "calendar") {
                VStack(spacing: 0) {
                    ForEach(days) { day in
                        if day.id != days.first?.id {
                            WeatherRule()
                        }
                        let isToday = day.id == today?.id
                        WeatherDayRow(
                            day: day,
                            isToday: isToday,
                            timeZone: timeZone,
                            span: span,
                            gradient: gradient,
                            current: isToday ? current : nil
                        )
                    }
                }
            }
        }
    }
}

private struct WeatherDayRow: View {
    private static let spacing: CGFloat = 10
    /// Wide enough for an abbreviated weekday, so that the glyphs line up. A
    /// minimum and not a width, because it does not grow with the text and
    /// would cut "Today" short at an accessibility size.
    private static let dayWidth: CGFloat = 58
    private static let glyphWidth: CGFloat = 40
    /// Wide enough for a two-figure temperature with its unit, and a minimum
    /// for the reason ``dayWidth`` is.
    private static let figureWidth: CGFloat = 44

    let day: WeatherDaySummary
    let isToday: Bool
    let timeZone: TimeZone
    let span: WeatherTemperatureSpan
    let gradient: Gradient
    let current: Measurement<UnitTemperature>?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // On one line, an accessibility text size cuts the day's name
                // and both figures to their first letters.
                VStack(spacing: Self.spacing / 2) {
                    HStack(spacing: Self.spacing) {
                        name
                        Spacer(minLength: 0)
                        glyph
                    }
                    HStack(spacing: Self.spacing) {
                        range
                    }
                }
                .padding(.vertical, WeatherCardMetrics.rowPadding)
            } else {
                HStack(spacing: Self.spacing) {
                    name
                        .frame(minWidth: Self.dayWidth, alignment: .leading)
                    glyph
                        .frame(minWidth: Self.glyphWidth)
                    range
                }
            }
        }
        .frame(minHeight: AccessibilityMetrics.minimumTapTarget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WeatherForecastClock.spokenWeekday(day.date, isToday: isToday, in: timeZone))
        .accessibilityValue(Self.spoken(day))
        // The same identifier on every row, so that a test can count the days.
        .accessibilityIdentifier("weather-detail-day")
    }

    private var name: some View {
        Text(WeatherForecastClock.weekday(day.date, isToday: isToday, in: timeZone))
            .font(.body.weight(.medium))
            .lineLimit(1)
    }

    private var glyph: some View {
        WeatherGlyph(symbolName: day.symbolName, precipitationChance: day.precipitationChance)
    }

    @ViewBuilder private var range: some View {
        Text(WeatherReadingFormat.temperature(day.lowTemperature, width: .narrow))
            .font(.body.weight(.medium))
            .foregroundStyle(.weatherDim)
            .lineLimit(1)
            .frame(minWidth: Self.figureWidth, alignment: .trailing)
        WeatherRangeBar(
            extent: span.extent(from: day.lowTemperature, to: day.highTemperature),
            marker: current.map(span.fraction(of:)),
            gradient: gradient
        )
        Text(WeatherReadingFormat.temperature(day.highTemperature, width: .narrow))
            .font(.body.weight(.medium))
            .lineLimit(1)
            .frame(minWidth: Self.figureWidth, alignment: .trailing)
    }

    /// What one day says aloud. The chance of rain is spoken only where the
    /// row draws it.
    private static func spoken(_ day: WeatherDaySummary) -> String {
        let reach = WeatherReadingFormat.spokenRange(of: day)
        guard let chance = WeatherReadingFormat.precipitationChance(day.precipitationChance) else {
            return reach
        }
        return String(localized: "\(reach), \(chance) chance of precipitation")
    }
}

/// One day's low to its high, as a stretch of the week's scale. The gradient
/// lies across the whole track, so a color means the same temperature on every
/// row.
private struct WeatherRangeBar: View {
    private static let thickness: CGFloat = 5
    private static let markerRing: CGFloat = 2
    private static let trackOpacity = 0.22

    /// The stretch of the scale this day covers, 0…1.
    let extent: ClosedRange<Double>
    /// Where the reading's temperature stands on the scale, on today's row.
    let marker: Double?
    let gradient: Gradient

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            // A day whose low is its high is drawn as a dot.
            let length = max((extent.upperBound - extent.lowerBound) * width, Self.thickness)
            let start = min(extent.lowerBound * width, width - length)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.black.opacity(Self.trackOpacity))
                LinearGradient(gradient: gradient, startPoint: .leading, endPoint: .trailing)
                    .mask(alignment: .leading) {
                        Capsule()
                            .frame(width: length)
                            .offset(x: start)
                    }
                if let marker {
                    // Held inside the day's own stretch, because the reading
                    // can be a degree outside the forecast's range.
                    let inset = Self.thickness / 2
                    let center = min(max(marker * width, start + inset), start + length - inset)
                    let diameter = Self.thickness + Self.markerRing
                    Circle()
                        .fill(.white)
                        .stroke(.black.opacity(Self.trackOpacity * 2), lineWidth: Self.markerRing)
                        .frame(width: diameter, height: diameter)
                        .offset(x: center - diameter / 2)
                }
            }
        }
        .frame(height: Self.thickness)
        .frame(minWidth: Self.thickness * 2)
        .accessibilityHidden(true)
    }
}

extension Color {
    init(_ tint: WeatherTint) {
        self.init(.sRGB, red: tint.red, green: tint.green, blue: tint.blue, opacity: 1)
    }
}
