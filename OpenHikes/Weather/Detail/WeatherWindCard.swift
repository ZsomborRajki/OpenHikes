//
//  WeatherWindCard.swift
//  OpenHikes
//
//  The wind, as rows and as a compass, whose arrow flies the way the wind
//  blows. One accessibility element, because a gust read out alone would be a
//  second wind.
//

import SwiftUI

struct WeatherWindCard: View {
    private static let compassSize: CGFloat = 116

    let wind: WeatherWind

    var body: some View {
        WeatherCard("Wind", systemImage: "wind") {
            WeatherBeside {
                WeatherRows(rows: rows)
            } trailing: {
                WeatherCompass(wind: wind)
                    .frame(width: Self.compassSize, height: Self.compassSize)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wind")
        .accessibilityValue(WeatherReadingFormat.wind(wind))
        .accessibilityIdentifier("weather-detail-wind")
    }

    /// No gust when the provider reports none, and no direction when the
    /// bearing is not a number.
    private var rows: [WeatherRowItem] {
        var items = [
            WeatherRowItem(
                id: "weather-detail-wind-speed",
                label: "Wind",
                value: WeatherReadingFormat.windSpeed(wind.speed)
            ),
        ]
        if let gust = wind.gust {
            items.append(
                WeatherRowItem(
                    id: "weather-detail-wind-gusts",
                    label: "Gusts",
                    value: WeatherReadingFormat.windSpeed(gust)
                )
            )
        }
        if let bearing = WeatherReadingFormat.windBearing(wind.direction) {
            items.append(WeatherRowItem(id: "weather-detail-wind-direction", label: "Direction", value: bearing))
        }
        return items
    }
}

/// A compass rose with the wind drawn across it and its speed in the middle.
/// Its lettering does not follow the reader's text size, because the frame
/// does not: the rows beside it do.
private struct WeatherCompass: View {
    /// The rose's measurements. A radius is a fraction of the rose's own, but
    /// for ``tailRadius``.
    private enum Rose {
        static let tickCount = 72
        static let majorEvery = 6
        static let tickLength: CGFloat = 7
        static let minorOpacity = 0.3
        static let majorOpacity = 0.75
        static let majorWidth: CGFloat = 1.5
        static let letterRadius: CGFloat = 0.68
        /// The middle is the figure's, and the arrow stops short of it.
        static let hubRadius: CGFloat = 0.46
        static let arrowWidth: CGFloat = 2.5
        static let headLength: CGFloat = 9
        static let headHalfWidth: CGFloat = 5
        static let tailRadius: CGFloat = 3.5
        static let cardinalStep = 90.0
        static let figureSize: CGFloat = 22
        static let unitSize: CGFloat = 11
        static let letterSize: CGFloat = 11
    }

    let wind: WeatherWind

    var body: some View {
        let speed = WeatherReadingFormat.windSpeedParts(wind.speed)
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            Self.drawTicks(in: &context, center: center, radius: radius)
            Self.drawLetters(in: &context, center: center, radius: radius)
            let degrees = wind.direction.converted(to: .degrees).value
            if degrees.isFinite {
                Self.drawArrow(in: &context, center: center, radius: radius, fromDegrees: degrees)
            }
        }
        .overlay {
            VStack(spacing: 0) {
                Text(verbatim: speed.figure)
                    .font(.system(size: Rose.figureSize, weight: .bold))
                    .monospacedDigit()
                Text(verbatim: speed.unit)
                    .font(.system(size: Rose.unitSize, weight: .semibold))
                    .foregroundStyle(.weatherDim)
            }
            .lineLimit(1)
            .fixedSize()
        }
        .accessibilityHidden(true)
    }

    /// A point on the rose: `degrees` clockwise from north, `distance` out
    /// from the middle.
    private static func point(_ center: CGPoint, degrees: Double, distance: CGFloat) -> CGPoint {
        let radians = Measurement(value: degrees, unit: UnitAngle.degrees).converted(to: .radians).value
        return CGPoint(x: center.x + sin(radians) * distance, y: center.y - cos(radians) * distance)
    }

    private static func drawTicks(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        for index in 0..<Rose.tickCount {
            let degrees = Double(index) * (Double(Rose.cardinalStep) * 4 / Double(Rose.tickCount))
            let isMajor = index.isMultiple(of: Rose.majorEvery)
            var tick = Path()
            tick.move(to: point(center, degrees: degrees, distance: radius - Rose.tickLength))
            tick.addLine(to: point(center, degrees: degrees, distance: radius))
            context.stroke(
                tick,
                with: .color(.white.opacity(isMajor ? Rose.majorOpacity : Rose.minorOpacity)),
                lineWidth: isMajor ? Rose.majorWidth : 1
            )
        }
    }

    /// The four points in the reader's own abbreviations.
    private static func drawLetters(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        for quarter in 0..<4 {
            let degrees = Double(quarter) * Rose.cardinalStep
            let bearing = Measurement(value: degrees, unit: UnitAngle.degrees)
            guard let letter = WeatherReadingFormat.windDirection(bearing) else { continue }
            context.draw(
                Text(verbatim: letter)
                    .font(.system(size: Rose.letterSize, weight: .bold))
                    .foregroundStyle(.weatherDim),
                at: point(center, degrees: degrees, distance: radius * Rose.letterRadius)
            )
        }
    }

    /// The wind's way across the rose: a ring where it comes from, a head
    /// where it is going.
    private static func drawArrow(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        fromDegrees: Double
    ) {
        let toDegrees = fromDegrees + Rose.cardinalStep * 2
        let hub = radius * Rose.hubRadius
        let tail = point(center, degrees: fromDegrees, distance: radius - Rose.tailRadius)
        let tip = point(center, degrees: toDegrees, distance: radius)
        let neck = point(center, degrees: toDegrees, distance: radius - Rose.headLength)

        var shaft = Path()
        shaft.move(to: point(center, degrees: fromDegrees, distance: radius - Rose.tailRadius * 2))
        shaft.addLine(to: point(center, degrees: fromDegrees, distance: hub))
        shaft.move(to: point(center, degrees: toDegrees, distance: hub))
        shaft.addLine(to: neck)
        context.stroke(shaft, with: .color(.white), style: StrokeStyle(lineWidth: Rose.arrowWidth, lineCap: .round))

        let ring = CGRect(
            x: tail.x - Rose.tailRadius,
            y: tail.y - Rose.tailRadius,
            width: Rose.tailRadius * 2,
            height: Rose.tailRadius * 2
        )
        context.stroke(Path(ellipseIn: ring), with: .color(.white), lineWidth: Rose.arrowWidth)

        let across = toDegrees + Rose.cardinalStep
        var head = Path()
        head.move(to: tip)
        head.addLine(to: point(neck, degrees: across, distance: Rose.headHalfWidth))
        head.addLine(to: point(neck, degrees: across, distance: -Rose.headHalfWidth))
        head.closeSubpath()
        context.fill(head, with: .color(.white))
    }
}
