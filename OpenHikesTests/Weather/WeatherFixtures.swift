//
//  WeatherFixtures.swift
//  OpenHikesTests
//
//  What the weather suites hand a ``WeatherManager`` and read back from it.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared

/// The App Group, in memory, as a list of what reached the widget, in order:
/// a temperature, or a `nil` for a clear.
nonisolated final class WeatherWidgetLog: @unchecked Sendable {
    private let lock = NSLock()
    private var written: [Double?] = []

    var all: [Double?] {
        lock.lock()
        defer { lock.unlock() }
        return written
    }

    private func record(_ write: Double?) {
        lock.lock()
        defer { lock.unlock() }
        written.append(write)
    }

    /// Writes here, with no widget to redraw.
    var publisher: WeatherWidgetPublisher {
        WeatherWidgetPublisher(
            reload: { /* no widget to redraw */ },
            store: WeatherWidgetPublisher.Store(
                load: { nil },
                save: { self.record($0.temperatureCelsius) },
                clear: { self.record(nil) }
            )
        )
    }
}

extension WeatherSnapshot {
    private static let fixtureCapture: TimeInterval = 1_000_000

    /// A clear sky at `celsius`, captured at one fixed moment unless told
    /// otherwise, so two of the same temperature are equal.
    static func clear(
        celsius: Double,
        takenAt: Date = Date(timeIntervalSinceReferenceDate: fixtureCapture),
        days: [WeatherDaySummary] = []
    ) -> WeatherSnapshot {
        WeatherSnapshot(
            symbolName: "sun.max.fill",
            temperature: Measurement(value: celsius, unit: UnitTemperature.celsius),
            conditionDescription: "Clear",
            capturedAt: takenAt,
            conditions: .preview,
            days: days
        )
    }
}
