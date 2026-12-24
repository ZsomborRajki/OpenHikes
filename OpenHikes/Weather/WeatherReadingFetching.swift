//
//  WeatherReadingFetching.swift
//  OpenHikes
//
//  The WeatherKit request behind the badge, on the far side of a seam
//  (*Deliberate test seams* in `AGENTS.md`). The seam is at
//  ``WeatherSnapshot``, which a suite can make, so only the mapping below is
//  out of a suite's reach.
//

import CoreLocation
import WeatherKit

@MainActor
protocol WeatherReadingFetching {
    func reading(at coordinate: CLLocationCoordinate2D) async throws -> WeatherSnapshot
}

struct WeatherKitReadings: WeatherReadingFetching {
    func reading(at coordinate: CLLocationCoordinate2D) async throws -> WeatherSnapshot {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let now = Date.now
        let span = WeatherDailyPolicy.spanToAsk(at: now)
        // One request, four datasets: the hours, the week and the alerts cost
        // nothing beyond the badge's own reading while they are asked for
        // here.
        let (reading, forecast, daily, alerts) = try await WeatherService.shared.weather(
            for: location,
            including: .current,
            .hourly,
            .daily(startDate: span.lowerBound, endDate: span.upperBound),
            .alerts
        )
        return WeatherSnapshot(
            reading,
            hourly: WeatherHourSummary.summaries(
                from: forecast,
                notBefore: reading.metadata.date
            ),
            // As of the request and not of the reading, which can be from
            // before midnight, when the week would end a day early.
            days: WeatherDaySummary.summaries(from: daily, asOf: now),
            // `nil` where nobody watches the place, which is not the same as
            // no alerts (``WeatherAlerts``).
            alerts: WeatherAlerts(alerts)
        )
    }
}
