//
//  WeatherHero.swift
//  OpenHikes
//
//  The head of the weather sheet: the place, the temperature, the sky in a
//  phrase and the day's range, straight on the sky and read aloud as one
//  element.
//

import SwiftUI

struct WeatherHero: View {
    private static let spacing: CGFloat = 2
    private static let titleLines = 2
    /// How far the temperature may shrink to stay on its one line at a large
    /// text size.
    private static let smallestScale = 0.5

    /// `nil` while it is on its way, with a spinner under the place's name.
    let snapshot: WeatherSnapshot?
    /// Which place the reading is for, or `nil` when it is simply here.
    let placeName: String?
    /// The trail the hiker asked about, where the title names its town.
    let eyebrow: String?
    /// The forecast day in progress, so that its range is the *Today* row's,
    /// or `nil` for no range (``WeatherToday``).
    let today: WeatherDaySummary?

    @ScaledMetric(relativeTo: .largeTitle) private var temperatureSize: CGFloat = 92

    var body: some View {
        VStack(spacing: Self.spacing) {
            if let eyebrow {
                // White, as every word on the bare sky is
                // (``WeatherSky/quietTextOpacity``).
                Text(verbatim: eyebrow)
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .lineLimit(1)
            }
            Self.title(for: placeName)
                .font(.title)
                .lineLimit(Self.titleLines)
                .multilineTextAlignment(.center)
            if let snapshot {
                Text(snapshot.formattedTemperature())
                    .font(.system(size: temperatureSize, weight: .thin))
                    .lineLimit(1)
                    .minimumScaleFactor(Self.smallestScale)
                Text(snapshot.conditionDescription)
                    .font(.title3.weight(.medium))
                    .multilineTextAlignment(.center)
                if let range = today.map(Self.range) {
                    Text(range)
                        .font(.title3.weight(.medium))
                }
            } else {
                // Close under the name: in a line as tall as the temperature's,
                // the largest text size can put it below a half sheet's fold.
                ProgressView()
                    .controlSize(.large)
                    .padding(WeatherCardMetrics.spacing)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            placeName.map { String(localized: "Conditions in \($0)") }
                ?? String(localized: "Current conditions")
        )
        .accessibilityValue(spoken)
        .accessibilityIdentifier("weather-detail-conditions")
    }

    /// What the sheet calls the place, here and in its bar.
    ///
    /// `Text` and not `placeName ?? "My Location"`, which is a `String` and
    /// would never be translated.
    static func title(for placeName: String?) -> Text {
        placeName.map { Text(verbatim: $0) } ?? Text("My Location")
    }

    var spoken: String {
        guard let snapshot else { return String(localized: "Loading") }
        let reading = "\(snapshot.spokenTemperature()), \(snapshot.conditionDescription)"
        guard let range = today.map(WeatherReadingFormat.spokenRange) else { return reading }
        return "\(reading), \(range)"
    }

    private static func range(of day: WeatherDaySummary) -> String {
        let highest = WeatherReadingFormat.temperature(day.highTemperature, width: .narrow)
        let lowest = WeatherReadingFormat.temperature(day.lowTemperature, width: .narrow)
        return String(
            localized: "H:\(highest) L:\(lowest)",
            comment: "The day's high and low temperature under the current one, abbreviated as Apple Weather does"
        )
    }
}

/// What the sheet says in the hero's place when no forecast came.
struct WeatherUnavailableNotice: View {
    private static let spacing: CGFloat = 8
    private static let verticalPadding: CGFloat = 32

    let placeName: String?

    @ScaledMetric(relativeTo: .largeTitle) private var glyphSize: CGFloat = 56

    var body: some View {
        VStack(spacing: Self.spacing) {
            // There is no "cloud.slash" in SF Symbols, and a name it lacks
            // draws nothing.
            Image(systemName: "icloud.slash")
                .font(.system(size: glyphSize, weight: .light))
                .accessibilityHidden(true)
            Text(
                placeName.map { String(localized: "No forecast for \($0)") }
                    ?? String(localized: "No forecast available")
            )
            .font(.title2.weight(.semibold))
            .accessibilityIdentifier("weather-detail-unavailable")
            Text("OpenHikes couldn\u{2019}t reach Apple Weather. It will try again automatically.")
                .font(.subheadline)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Self.verticalPadding)
    }
}
