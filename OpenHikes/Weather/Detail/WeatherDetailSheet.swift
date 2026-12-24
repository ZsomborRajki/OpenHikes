//
//  WeatherDetailSheet.swift
//  OpenHikes
//
//  What the weather badge opens: the conditions in full, how old the reading
//  is, and Apple Weather's credits, laid out as Apple's own Weather is. All of
//  it is in the reading the badge already holds, so no panel makes a request.
//
//  **Light on dark at every hour and in both appearances**, because the sky
//  behind it is (``WeatherSky``). `colorScheme` is set for everything here, and
//  nothing asks the system which appearance it is in.
//
//  Presented from inside the map sheet's contents, or from a place card over
//  them, because a sheet attached to the badge or the map never appears: see
//  ``MapControlModals``.
//

import Foundation
import SwiftUI

/// Whether the weather detail sheet is up.
///
/// A reference type, because the badge raises it and the map sheet's contents
/// present it. A `@State` flag would re-run the root view, which draws the map,
/// each time it changed.
@Observable
final class WeatherDetailPresentation {
    private(set) var isPresented = false

    /// Building it reads the flag, so it is built in the modifier that presents
    /// the sheet and nowhere above (*Render isolation, in practice* in
    /// `AGENTS.md`).
    var isPresentedBinding: Binding<Bool> {
        Binding(get: { self.isPresented }, set: { self.isPresented = $0 })
    }

    func present() {
        isPresented = true
    }
}

extension View {
    func weatherDetailSheet(
        _ modals: MapControlModals,
        from presenter: MapControlModals.Presenter,
        weather: WeatherManager
    ) -> some View {
        modifier(WeatherDetailSheetModifier(modals: modals, presenter: presenter, weather: weather))
    }
}

private struct WeatherDetailSheetModifier: ViewModifier {
    let modals: MapControlModals
    let presenter: MapControlModals.Presenter
    let weather: WeatherManager
    // periphery:ignore - read only as `$detent`, the binding
    // `.presentationDetents(_:selection:)` takes.
    /// Whole, because SwiftUI opens a sheet at its smallest detent unless it is
    /// given a selection, and a half sheet shows only the temperature and the
    /// hours. The half stays on offer, for a hiker who wants the map back.
    @State private var detent: PresentationDetent = .large

    func body(content: Content) -> some View {
        content.sheet(isPresented: modals.binding(modals.weatherDetail.isPresentedBinding, for: presenter)) {
            WeatherDetailView(weather: weather)
                // Both, because at an accessibility text size Apple Weather's
                // credits in full do not fit a half sheet, and a legal notice
                // has to be readable.
                .presentationDetents([.medium, .large], selection: $detent)
                .presentationDragIndicator(.visible)
        }
    }
}

struct WeatherDetailView: View {
    private static let titleFade = 0.2

    let weather: WeatherManager

    @Environment(\.locale) private var locale
    /// How far the sheet scrolls before its title moves into the bar: about
    /// where the place's name, under Apple Weather's credits, leaves the top.
    @ScaledMetric(relativeTo: .title) private var titleFold: CGFloat = 112

    /// `nil` until WeatherKit answers, and for good if it never does.
    @State private var marks: WeatherAttributionMarks?
    @State private var titleIsInBar = false

    var body: some View {
        NavigationStack {
            WeatherDetailPage(
                weather: weather,
                placeName: placeName,
                eyebrow: eyebrow,
                clock: forecastClock(locale: locale),
                marks: marks
            )
            .onScrollGeometryChange(for: Bool.self) { [titleFold] geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > titleFold
            } action: { _, isPast in
                titleIsInBar = isPast
            }
            .navigationTitle(barTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // The head of the sheet names the place, so the bar does only
                // once that has scrolled away.
                ToolbarItem(placement: .principal) {
                    barTitle
                        .font(.headline)
                        .lineLimit(1)
                        .opacity(titleIsInBar ? 1 : 0)
                        .animation(.easeInOut(duration: Self.titleFade), value: titleIsInBar)
                        .accessibilityHidden(!titleIsInBar)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    DismissButton()
                        .accessibilityIdentifier("weather-detail-done")
                }
            }
        }
        // On the stack, so that the bar's buttons take it too.
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .task { marks = await AppleWeatherAttribution.marks() }
        // Apart from the credits' task, so that neither waits on the other.
        .weatherPlaceLookup(weather)
    }

    /// The city the forecast is for, and the subject's own name only where no
    /// city is known: a trail's is the hike's title, which does not say where
    /// the forecast is for (``WeatherPlaceNaming``). `nil` when it is simply
    /// here.
    private var placeName: String? {
        weather.cityName ?? weather.state.subject?.placeName
    }

    /// The trail the hiker asked about, where the title names its town.
    private var eyebrow: String? {
        guard let city = weather.cityName, let asked = weather.state.subject?.placeName, asked != city else {
            return nil
        }
        return asked
    }

    private var barTitle: Text {
        WeatherHero.title(for: placeName)
    }
}

/// The sheet under its bar: the sky, and the panels on it.
///
/// **One moment and one day for both.** The sky asks whether the sun is up and
/// the *Daylight* card draws where it is, so read apart they can put a night
/// sky over a card with the sun up. A view of its own, or a title moving into
/// the bar would draw the sky at a later moment than the panels.
struct WeatherDetailPage: View {
    private static let bottomPadding: CGFloat = 24

    let weather: WeatherManager
    let placeName: String?
    let eyebrow: String?
    let clock: WeatherForecastClock
    let marks: WeatherAttributionMarks?

    var body: some View {
        let now = Date.now
        let calendar = WeatherForecastDay.calendar(in: clock.zone)
        let snapshot = weather.current
        let days = snapshot.map { upcomingDays(of: $0, asOf: now, calendar: calendar) } ?? []
        let today = snapshot.flatMap { reading in
            WeatherToday(week: days, asOf: now, readingTakenAt: reading.capturedAt, calendar: calendar)
        }
        let sky = snapshot.map { WeatherSky($0, today: today, asOf: now) } ?? .unknown
        ScrollView {
            // Not a lazy stack: a panel below its fold is absent from the
            // element tree, where the UI tests look for the wind.
            VStack(spacing: WeatherCardMetrics.spacing) {
                switch weather.state {
                case .idle:
                    // Reached with the sheet open where a recording begins
                    // before any fix: until one comes, nothing is asked for.
                    EmptyView()
                // One branch, so that the head is the same element once the
                // reading lands, and VoiceOver keeps its place on it.
                case .loading, .reading:
                    // Above the head, because App Review looks for it there: in
                    // view as the sheet opens, at either height and at any text
                    // size (``WeatherAttributionBanner``).
                    WeatherAttributionBanner(marks: marks)
                    WeatherHero(snapshot: snapshot, placeName: placeName, eyebrow: eyebrow, today: today?.day)
                    if let snapshot {
                        WeatherReading(snapshot: snapshot, now: now, days: days, today: today, clock: clock)
                    }
                case .unavailable:
                    WeatherUnavailableNotice(placeName: placeName)
                }
                WeatherDataSource(marks: marks)
            }
            .frame(maxWidth: WeatherCardMetrics.readableWidth)
            .padding(.horizontal, WeatherCardMetrics.margin)
            .padding(.bottom, Self.bottomPadding)
            .frame(maxWidth: .infinity)
        }
        .background { WeatherSkyBackdrop(sky: sky) }
        .environment(\.weatherSky, sky)
    }

    /// The days still to come, today among them. Trimmed again here, because a
    /// reading that was kept can begin on a day that is over
    /// (``WeatherToday``).
    private func upcomingDays(
        of snapshot: WeatherSnapshot,
        asOf now: Date,
        calendar: Calendar
    ) -> [WeatherDaySummary] {
        WeatherDaySummary.upcoming(in: snapshot.days, asOf: now, calendar: calendar)
    }
}

/// A reading, panel by panel under the head: a warning above everything the
/// weather is merely doing, then what a hiker acts on soonest first.
private struct WeatherReading: View {
    let snapshot: WeatherSnapshot
    let now: Date
    let days: [WeatherDaySummary]
    let today: WeatherToday?
    let clock: WeatherForecastClock

    var body: some View {
        let hours = WeatherHourSummary.upcoming(in: snapshot.hourly, asOf: now)
        if case .active(let alerts) = snapshot.alerts {
            WeatherAlertsCard(alerts: WeatherAlertSummary.worstFirst(alerts))
        }
        if !hours.isEmpty {
            WeatherHourlyCard(hours: hours, now: now, clock: clock)
        }
        WeatherDailyCard(
            days: days,
            today: today?.day,
            current: today?.holdsReading == true ? snapshot.temperature : nil,
            timeZone: clock.zone
        )
        WeatherExposureTiles(temperature: snapshot.temperature, conditions: snapshot.conditions)
        WeatherWindCard(wind: snapshot.conditions.wind)
        // Today's light and never the reading's own, whose sunset is last
        // evening's once midnight has passed.
        if let daylight = today?.daylight, daylight.hasDaylightTimes {
            WeatherDaylightCard(daylight: daylight, now: now, clock: clock)
        }
        WeatherContextTiles(conditions: snapshot.conditions)
        WeatherStandingCard(snapshot: snapshot, now: now)
    }
}

private struct WeatherSkyBackdrop: View {
    private static let change = 0.6

    let sky: WeatherSky

    var body: some View {
        LinearGradient(
            colors: [sky.backdrop.zenith, sky.backdrop.horizon].map { Color(hex: $0) ?? .black },
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .animation(.easeInOut(duration: Self.change), value: sky)
    }
}

#Preview("Weather detail") {
    // Inert, because a preview runs against the developer's own App Group and
    // would write to the widgets there.
    let manager = WeatherManager(widgetPublisher: .inert)
    return WeatherDetailView(weather: manager)
}
