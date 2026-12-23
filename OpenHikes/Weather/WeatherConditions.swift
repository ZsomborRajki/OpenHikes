//
//  WeatherConditions.swift
//  OpenHikes
//
//  The part of a reading the badge has no room for, in Foundation's own types
//  and without WeatherKit, for the reason ``WeatherSnapshot`` gives.
//
//  Every measurement keeps the unit WeatherKit sent it in, and is converted as
//  it is drawn (``WeatherReadingFormat``).
//

import Foundation

nonisolated struct WeatherWind: Codable, Equatable, Sendable {
    var speed: Measurement<UnitSpeed>
    /// The direction the wind blows from, as every forecast gives it.
    var direction: Measurement<UnitAngle>
    /// `nil` when the provider reports no gust above the sustained speed.
    var gust: Measurement<UnitSpeed>?
}

/// How much ultraviolet there is, in the World Health Organization's bands.
/// The provider's own answer, never worked out again from the number.
///
/// The raw values are written out because they are stored with the reading:
/// renaming a case must not change them.
nonisolated enum WeatherUVCategory: String, Codable, Equatable, Sendable, CaseIterable {
    case extreme = "extreme"
    case high = "high"
    case low = "low"
    case moderate = "moderate"
    case veryHigh = "veryHigh"

    var label: String {
        switch self {
        case .low: String(localized: "Low")
        case .moderate: String(localized: "Moderate")
        case .high: String(localized: "High")
        case .veryHigh: String(localized: "Very High")
        case .extreme: String(localized: "Extreme")
        }
    }
}

nonisolated struct WeatherUVIndex: Codable, Equatable, Sendable {
    /// Where the drawn scale ends. The index has no top, but the World Health
    /// Organization's last band begins at eleven.
    static let scaleTop = 11

    var value: Int
    var category: WeatherUVCategory

    /// How far along that scale this index is, 0…1.
    var scaleFraction: Double {
        Double(min(max(value, 0), Self.scaleTop)) / Double(Self.scaleTop)
    }
}

/// How the temperature it feels like stands to the temperature it is. A
/// reading cannot say whether wind or humidity is to blame, so neither does
/// the sheet.
nonisolated enum WeatherFeel: Equatable, Sendable {
    case colder
    case similar
    case warmer

    /// In degrees Celsius. Closer than this, the two figures drawn are the
    /// same or one apart by rounding.
    static let threshold = 1.0

    init(apparent: Measurement<UnitTemperature>, actual: Measurement<UnitTemperature>) {
        let difference = apparent.converted(to: .celsius).value - actual.converted(to: .celsius).value
        if difference <= -Self.threshold {
            self = .colder
        } else if difference >= Self.threshold {
            self = .warmer
        } else {
            self = .similar
        }
    }

    var caption: String {
        switch self {
        case .colder: String(localized: "Colder than the actual temperature.")
        case .similar: String(localized: "Similar to the actual temperature.")
        case .warmer: String(localized: "Warmer than the actual temperature.")
        }
    }
}

/// Everything in the reading but the symbol, the temperature and the sentence.
/// One value, because ``WeatherSnapshot``'s initializer would otherwise be
/// past `function_parameter_count`.
nonisolated struct WeatherConditions: Codable, Equatable, Sendable {
    var apparentTemperature: Measurement<UnitTemperature>
    var dewPoint: Measurement<UnitTemperature>
    var humidity: Double
    var cloudCover: Double
    var pressure: Measurement<UnitPressure>
    var uvIndex: WeatherUVIndex
    var visibility: Measurement<UnitLength>
    /// Depth per hour. A length, though WeatherKit calls it a speed, which
    /// `usage: .general` would draw as "0.0 mph".
    var precipitationIntensity: Measurement<UnitLength>
    var wind: WeatherWind
}

#if DEBUG
extension WeatherConditions {
    private enum Preview {
        static let apparentCelsius: Double = 10
        static let dewPointCelsius: Double = 7
        static let humidity = 0.72
        static let cloudCover = 0.45
        static let pressureHectopascals: Double = 1013
        static let uvIndex = 3
        static let visibilityKilometers: Double = 10
        static let precipitationMillimeters: Double = 0
        static let windKilometersPerHour: Double = 14
        /// A point whose abbreviation cannot be taken for a mis-indexed
        /// neighbour's.
        static let windFromDegrees: Double = 315
        static let gustKilometersPerHour: Double = 22
    }

    /// One filled-in reading, for previews, the `--ui-test-weather` fixture
    /// and suites. Every field differs from the others, so a row wired to the
    /// wrong one shows it.
    ///
    /// `#if DEBUG` and not a default on the initializer, which would ship.
    static let preview = Self(
        apparentTemperature: Measurement(value: Preview.apparentCelsius, unit: .celsius),
        dewPoint: Measurement(value: Preview.dewPointCelsius, unit: .celsius),
        humidity: Preview.humidity,
        cloudCover: Preview.cloudCover,
        pressure: Measurement(value: Preview.pressureHectopascals, unit: .hectopascals),
        uvIndex: WeatherUVIndex(value: Preview.uvIndex, category: .moderate),
        visibility: Measurement(value: Preview.visibilityKilometers, unit: .kilometers),
        precipitationIntensity: Measurement(
            value: Preview.precipitationMillimeters,
            unit: .millimeters
        ),
        wind: WeatherWind(
            speed: Measurement(value: Preview.windKilometersPerHour, unit: .kilometersPerHour),
            direction: Measurement(value: Preview.windFromDegrees, unit: .degrees),
            gust: Measurement(value: Preview.gustKilometersPerHour, unit: .kilometersPerHour)
        )
    )
}
#endif
