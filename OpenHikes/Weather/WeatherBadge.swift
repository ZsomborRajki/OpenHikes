//
//  WeatherBadge.swift
//  OpenHikes
//
//  The forecast over the map: a symbol, a temperature, and a way into the
//  sheet.
//
//  It draws a state, and only ``WeatherBadgeState/idle`` draws nothing. A
//  forecast that could not be had is drawn too, or it would look like a
//  feature that is not there. The place is left to VoiceOver and to the sheet,
//  because its name would cover the map.
//
//  The tap presents nothing here: a `.sheet` attached beside the permanent map
//  sheet never appears (*The map screen* in `AGENTS.md`), so
//  ``MapControlModals`` carries it.
//
//  The dimming runs on a clock of this view's own, one sleep to one deadline.
//  Nothing new arrives to redraw a stale reading, and a clock read above would
//  re-run the map screen, whose body the overlay is inlined into.
//

import CoreLocation
import Foundation
import SwiftUI

struct WeatherBadge: View {
    /// How far a stale reading and an unavailable one fade. Only the contents
    /// do: a faded capsule would leave nothing to read on the map.
    private static let staleOpacity: Double = 0.45
    private static let contentSpacing: CGFloat = 8
    private static let horizontalPadding: CGFloat = 14

    /// Under the strip *Search this area* is centred in, in both of the
    /// screen's shapes: beside it, the two overlapped on a 6.3-inch phone.
    ///
    /// Measured from the safe area as the strip is: its inset, a pill's
    /// height, then ``stripSpacing``. Not private, because the view that
    /// places the badge reads it, and so does what hangs under the pill.
    static let topPadding: CGFloat =
        MapView.controlInset + AccessibilityMetrics.minimumTapTarget + stripSpacing
    static let leadingPadding: CGFloat = 16
    /// The gap the strip's own caption keeps from the pill.
    private static let stripSpacing: CGFloat = 6
    private static let verticalPadding: CGFloat = 8

    /// The text style that decides the capsule's height: the symbol is taller
    /// than the temperature.
    private static let heightDrivingTextStyle: Font.TextStyle = .title3

    let state: WeatherBadgeState
    /// The appearance the map under the badge keeps, whatever the phone's
    /// (``MapBase/chrome``). The badge is over the map view and not in it, so
    /// it does not take the map's override: without this, dark mode drew white
    /// on clear glass over light tiles.
    var chrome = MapChrome.system
    let onTap: () -> Void

    /// Here and not on the root view, because `@State` invalidates the view
    /// that declares it.
    @State private var isStale = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Self.contentSpacing) {
                contents
            }
            .opacity(isDimmed ? Self.staleOpacity : 1)
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, Self.verticalPadding)
            // Clear glass, because the regular kind frosts out the map it
            // covers, MapKit's scale included.
            .glassSurface(.clear.interactive(), in: .capsule)
            .minimumTapTarget()
        }
        .buttonStyle(.plain)
        // Around the glass as well as the contents, because clear glass
        // resolves its own light and dark. A transform, so that over Apple's
        // maps the phone's own appearance passes through.
        .transformEnvironment(\.colorScheme) { scheme in
            if let kept = chrome.colorScheme { scheme = kept }
        }
        .task(id: state.snapshot?.capturedAt) { await trackStaleness() }
        // The label replaces what the button's contents would spell out. Not
        // `.accessibilityElement(children: .ignore)`, which leaves the button
        // itself in the tree underneath, labelled with the bare temperature.
        .accessibilityLabel(state.badgeAccessibilityLabel)
        .accessibilityValue(spokenValue)
        .accessibilityHint("Shows the conditions and where this forecast comes from")
        .accessibilityIdentifier("weather-badge")
    }

    @ViewBuilder private var contents: some View {
        switch state {
        case .idle:
            // Unreachable: the overlay builds no badge while idle.
            EmptyView()
        case .loading:
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
        case .reading(let snapshot, _):
            // Not multicolor: its clouds are white in both appearances, and
            // vanished into light glass.
            Image(systemName: snapshot.symbolName)
                .symbolRenderingMode(.hierarchical)
                .font(.system(Self.heightDrivingTextStyle))
                .accessibilityHidden(true)
            Text(snapshot.formattedTemperature())
                .font(.headline)
        case .unavailable:
            // There is no "cloud.slash" in SF Symbols, and a name it lacks
            // draws nothing.
            Image(systemName: "icloud.slash")
                .font(.system(Self.heightDrivingTextStyle))
                .accessibilityHidden(true)
        }
    }

    private var isDimmed: Bool {
        switch state {
        case .idle, .loading: false
        case .reading: isStale
        case .unavailable: true
        }
    }

    /// What VoiceOver reads out. When the reading was taken is spoken once it
    /// is stale, because the dimming says that only to the eye. The time and
    /// not the age, which would stand still until the next reading.
    private var spokenValue: String {
        switch state {
        case .idle:
            ""
        case .loading:
            String(localized: "Loading")
        case .unavailable:
            String(localized: "Not available")
        case .reading(let snapshot, _):
            if isStale {
                String(
                    localized: """
                        \(snapshot.spokenTemperature()), \(snapshot.conditionDescription), last updated \
                        \(snapshot.formattedCaptureTime())
                        """
                )
            } else {
                "\(snapshot.spokenTemperature()), \(snapshot.conditionDescription)"
            }
        }
    }

    /// Marks the reading stale, now or at the moment it becomes so. A restored
    /// reading, or a return from the background, can be past its deadline
    /// already.
    private func trackStaleness() async {
        guard let snapshot = state.snapshot else {
            isStale = false
            return
        }
        isStale = snapshot.isStale()
        guard !isStale else { return }
        let remaining = snapshot.stalenessDate().timeIntervalSinceNow
        try? await Task.sleep(for: .seconds(max(0, remaining)))
        guard !Task.isCancelled else { return }
        isStale = true
    }
}

extension WeatherBadgeState {
    /// What the badge is about. A searched place is named here though the
    /// capsule does not draw it: "Current weather" would be wrong for a city
    /// far away.
    var badgeAccessibilityLabel: String {
        guard let subject else { return String(localized: "Current weather") }
        switch subject {
        case .me: return String(localized: "Current weather")
        case .place(_, let name): return String(localized: "Weather in \(name)")
        case .trail: return String(localized: "Trail weather")
        }
    }
}

// `#Preview` compiles in Release too, where `WeatherConditions.preview` does
// not exist.
#if DEBUG
#Preview("Fresh, here") {
    WeatherBadge(
        state: .reading(
            WeatherSnapshot(
                symbolName: "cloud.sun.fill",
                temperature: Measurement(value: 12, unit: UnitTemperature.celsius),
                conditionDescription: "Partly Cloudy",
                capturedAt: .now,
                conditions: .preview
            ),
            subject: .me(.init(latitude: 47.4979, longitude: 19.0402))
        ),
        onTap: { /* preview */ }
    )
}

#Preview("Fresh, a searched place") {
    WeatherBadge(
        state: .reading(
            WeatherSnapshot(
                symbolName: "sun.max.fill",
                temperature: Measurement(value: 24, unit: UnitTemperature.celsius),
                conditionDescription: "Clear",
                capturedAt: .now,
                conditions: .preview
            ),
            subject: .place(.init(latitude: 47.4979, longitude: 19.0402), name: "Budapest")
        ),
        onTap: { /* preview */ }
    )
}

#Preview("Stale") {
    WeatherBadge(
        state: .reading(
            WeatherSnapshot(
                symbolName: "cloud.rain.fill",
                temperature: Measurement(value: 4, unit: UnitTemperature.celsius),
                conditionDescription: "Rain",
                capturedAt: .now.addingTimeInterval(-WeatherPollingPolicy.standard.stalenessInterval),
                conditions: .preview
            ),
            subject: .me(.init(latitude: 47.4979, longitude: 19.0402))
        ),
        onTap: { /* preview */ }
    )
}

#Preview("Loading") {
    WeatherBadge(
        state: .loading(.place(.init(latitude: 47.4979, longitude: 19.0402), name: "Budapest")),
        onTap: { /* preview */ }
    )
}

#Preview("Unavailable") {
    WeatherBadge(
        state: .unavailable(.me(.init(latitude: 47.4979, longitude: 19.0402))),
        onTap: { /* preview */ }
    )
}
#endif
