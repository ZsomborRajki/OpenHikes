//
//  WeatherWidgetPublisher.swift
//  OpenHikes
//
//  Hands the badge's reading to the home screen widget, which cannot fetch
//  one, and decides whether that is worth a redraw.
//
//  **The write and the redraw are separate decisions.** Every reading is
//  written, for whenever WidgetKit next builds a timeline. Only one that
//  changes what is drawn asks for a redraw, because reloads are rationed, and
//  at whole degrees most refreshes change nothing.
//
//  Not held back by `TrailWidgetReload.requestUnlessRecording()`: the widget
//  draws a temperature during a recording too.
//

import Foundation
import OpenHikesShared
import WidgetKit

nonisolated struct WeatherWidgetPublisher: Sendable {
    /// What a granted request does. Only tests supply one.
    typealias Reload = @Sendable () -> Void

    /// The App Group half, behind a seam. The app's test bundle is one process
    /// with the real container, and a suite that builds a ``WeatherManager``
    /// for something else would write into the file another suite is asserting
    /// on.
    struct Store: Sendable {
        var load: @Sendable () -> SharedWeatherReading?
        var save: @Sendable (SharedWeatherReading) -> Void
        var clear: @Sendable () -> Void

        static let appGroup = Self(
            load: { SharedStore.loadWeatherReading() },
            save: { SharedStore.saveWeatherReading($0) },
            clear: { SharedStore.clearWeatherReading() }
        )
    }

    static let system = Self()

    /// Writes nowhere and redraws nothing, for a ``WeatherManager`` whose
    /// suite is not about the widget.
    static let inert = Self(
        reload: { /* no widget to redraw */ },
        store: Store(
            load: { nil },
            save: { _ in /* nothing to write to */ },
            clear: { /* nothing to clear */ }
        )
    )

    private let reload: Reload
    private let store: Store

    init(
        reload: @escaping Reload = {
            WidgetCenter.shared.reloadTrailWidgets()
        },
        store: Store = .appGroup
    ) {
        self.reload = reload
        self.store = store
    }

    /// What the widgets would put on screen for one reading. The subject is
    /// part of it, because each draws the number only beside what it is about
    /// (`SharedWeatherReading.Subject`).
    struct Drawing: Equatable {
        let temperature: String
        let subject: SharedWeatherReading.Subject
    }

    /// What the widgets would draw for `reading`, or `nil` for no temperature.
    ///
    /// The rendered string and not the stored Celsius: two readings a tenth of
    /// a degree apart draw one number, and where it changes depends on the
    /// reader's unit.
    ///
    /// An expired reading draws nothing. Without that, a fresh reading equal
    /// to the expired one it replaces would ask for no redraw, and the corner
    /// would stay blank.
    static func drawing(
        for reading: SharedWeatherReading?,
        asOf now: Date = .now,
        locale: Locale = .autoupdatingCurrent
    ) -> Drawing? {
        guard let reading, !reading.isExpired(asOf: now) else { return nil }
        return Drawing(temperature: reading.formatted(locale: locale), subject: reading.subject)
    }

    /// Writes `reading`, or clears the stored one for `nil`, and asks for a
    /// redraw only if some widget would draw something else.
    ///
    /// `@concurrent`, because the caller is on the main actor and this is file
    /// work. Calls in a row have to be chained
    /// (``WeatherManager/publish(_:)``).
    ///
    /// The redraw is decided by what the store holds after the write. One that
    /// did not land, as when the container is still locked, changes no picture
    /// and spends no reload.
    ///
    /// - Returns: whether the redraw was asked for.
    @concurrent
    @discardableResult func publish(
        _ reading: SharedWeatherReading?,
        asOf now: Date = .now,
        locale: Locale = .autoupdatingCurrent
    ) async -> Bool {
        let previous = store.load()
        if let reading {
            store.save(reading)
        } else {
            store.clear()
        }
        let before = Self.drawing(for: previous, asOf: now, locale: locale)
        let after = Self.drawing(for: store.load(), asOf: now, locale: locale)
        guard before != after else { return false }
        reload()
        return true
    }
}

extension WeatherBadgeState {
    /// Whether a move to this state is worth telling the widget about. Not for
    /// ``WeatherBadgeState/loading(_:)``, which soon becomes a reading or
    /// ``WeatherBadgeState/unavailable(_:)``: it would empty the corner and
    /// fill it again, for two reloads.
    var publishesToWidget: Bool {
        if case .loading = self { return false }
        return true
    }

    /// The reading this state hands the widget, or `nil` for a state that has
    /// none.
    ///
    /// `unavailable` gives `nil` and does not leave the last one standing: the
    /// widget cannot say "could not", and the last valley's temperature must
    /// not stay up for a trail whose forecast failed.
    var sharedReading: SharedWeatherReading? {
        guard case let .reading(snapshot, subject) = self else { return nil }
        return SharedWeatherReading(
            temperatureCelsius: snapshot.temperature
                .converted(to: .celsius)
                .value,
            capturedAt: snapshot.capturedAt,
            subject: subject.sharedSubject
        )
    }
}

nonisolated extension WeatherSubject {
    /// What the widget is told a reading is about.
    var sharedSubject: SharedWeatherReading.Subject {
        switch self {
        case .me: .hiker
        case .place: .place
        case .trail(_, let hikeID, _): .trail(hikeID: hikeID)
        }
    }
}
