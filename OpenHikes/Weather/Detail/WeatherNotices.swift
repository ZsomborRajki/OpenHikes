//
//  WeatherNotices.swift
//  OpenHikes
//
//  What the weather sheet says about the reading: the warnings that stand over
//  the place, whether anybody watches for them, and how old the reading is.
//

import SwiftUI

// MARK: - Severe-weather alerts

/// The alerts that stand over this place.
///
/// Every alert is drawn: ``WeatherAlertPolicy/interruptionThreshold`` is the
/// banner's alone.
///
/// The whole row is the link to the issuing authority's page, which
/// WeatherKit's terms ask for (``WeatherAlerts``).
struct WeatherAlertsCard: View {
    private static let spacing: CGFloat = 12
    private static let lineSpacing: CGFloat = 2

    /// Worst first, by ``WeatherAlertSummary/worstFirst(_:)``.
    let alerts: [WeatherAlertSummary]

    var body: some View {
        WeatherCard("Weather Warnings", systemImage: "exclamationmark.triangle.fill") {
            VStack(spacing: 0) {
                ForEach(alerts) { alert in
                    if alert.id != alerts.first?.id {
                        WeatherRule()
                    }
                    Link(destination: alert.detailsURL) {
                        row(alert)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("weather-detail-alert")
                    // The link's label does not say that it leaves the app.
                    .accessibilityHint("Opens the full warning from \(alert.source)")
                }
            }
        }
    }

    private func row(_ alert: WeatherAlertSummary) -> some View {
        HStack(spacing: Self.spacing) {
            Image(systemName: alert.severity.symbolName)
                .font(.title3)
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Self.lineSpacing) {
                Text(alert.summary)
                    .font(.headline)
                Text("Issued by \(alert.source)")
                    .font(.footnote)
                    .foregroundStyle(.weatherDim)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.weatherDim)
                .accessibilityHidden(true)
        }
        .padding(.vertical, WeatherCardMetrics.rowPadding)
        .frame(minHeight: AccessibilityMetrics.minimumTapTarget)
        .contentShape(.rect)
    }
}

// MARK: - The reading's standing

/// Whether anybody is watching for warnings here, and how old the reading is.
///
/// *None* and *Not reported here* are opposite facts and are never drawn alike
/// (``WeatherAlerts``). An alert that stands is at the head of the sheet
/// instead.
struct WeatherStandingCard: View {
    private static let noteSpacing: CGFloat = 8

    let snapshot: WeatherSnapshot
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Self.noteSpacing) {
            WeatherRows(rows: rows)
                .padding(.horizontal, WeatherCardMetrics.padding)
                .weatherCardSurface()

            if case .unavailable = snapshot.alerts {
                note("Apple Weather has no severe-weather source for this area.")
            }
            if snapshot.isStale(asOf: now) {
                note(
                    "OpenHikes hasn\u{2019}t been able to refresh this reading, so it\u{2019}s shown dimmed on the map."
                )
            }
        }
    }

    private var rows: [WeatherRowItem] {
        var items: [WeatherRowItem] = []
        switch snapshot.alerts {
        case .clear:
            items.append(
                WeatherRowItem(id: "weather-detail-alerts-clear", label: "Warnings", value: String(localized: "None"))
            )
        case .unavailable:
            items.append(
                WeatherRowItem(
                    id: "weather-detail-alerts-unavailable",
                    label: "Warnings",
                    value: String(localized: "Not reported here")
                )
            )
        case .active:
            break
        }
        items.append(
            WeatherRowItem(
                id: "weather-detail-updated",
                label: "Updated",
                value: snapshot.capturedAt.formatted(date: .omitted, time: .shortened)
            )
        )
        items.append(WeatherRowItem(id: "weather-detail-age", label: "Age", value: snapshot.formattedAge(asOf: now)))
        return items
    }

    /// A footnote on the bare sky, and so in white
    /// (``WeatherSky/quietTextOpacity``).
    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .padding(.horizontal, WeatherCardMetrics.padding)
    }
}
