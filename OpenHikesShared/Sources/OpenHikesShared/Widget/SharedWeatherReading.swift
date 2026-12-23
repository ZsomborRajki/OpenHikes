//
//  SharedWeatherReading.swift
//  OpenHikesShared
//
//  The one temperature the widgets draw, written by the app, which has all of
//  WeatherKit.
//
//  A file of its own and no field of the trail snapshot: a snapshot is written
//  as often as every 45 seconds and belongs to one hike, and a reading changes
//  a few times an hour and is about wherever the badge points.
//
//  It says what it is about (``Subject``), because every placed widget reads
//  this one file and has no room for a place's name: a widget draws the number
//  only beside what the number describes.
//
//  Celsius on the wire, because a later build reads it back, and the bytes must
//  not depend on the unit the provider used. The reader converts.
//

import Foundation

/// The temperature the app's weather badge is showing, handed to the widget.
public struct SharedWeatherReading: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    /// The Apple Weather trademark in text, " Weather".
    ///
    /// WeatherKit's terms require the mark wherever its data is shown. The widget
    /// cannot wait for the image Apple publishes, and the app shows this while
    /// that image loads. U+F8FF is the Apple glyph in Apple's system fonts, which
    /// both targets draw it in.
    public static let attributionMark = "\u{F8FF} Weather"

    /// How old a reading may get before the widget stops drawing it.
    ///
    /// Far looser than the half-hour the badge dims at, because WidgetKit redraws
    /// a trail nobody is walking a few times a day, and the badge's limit would
    /// leave the corner empty nearly always. Past three hours the number is no
    /// longer roughly true, and on a hike a temperature is safety information.
    ///
    /// The widget's timeline drops the reading at ``expiresAt`` and asks for a
    /// reload then.
    public static let maximumAge: TimeInterval = 3 * 60 * 60

    public let schemaVersion: Int

    /// The reading, in Celsius.
    public var temperatureCelsius: Double

    /// When the provider took the reading, not when this was written.
    public var capturedAt: Date

    /// What the badge was pointed at when it showed this reading.
    public var subject: Subject

    /// What a reading is about, reduced to what the widget can match against what
    /// it draws.
    ///
    /// An identity and no coordinate: a trail's subject follows the hiker along
    /// it, and a position here would make every step another subject, and a redraw.
    public enum Subject: Codable, Sendable, Equatable {
        /// Wherever the hiker is, which is a recording's subject.
        case hiker
        case trail(hikeID: UUID)
        /// A searched place. Never a trail or the hiker, however near it is.
        case place
    }

    /// Fails for a temperature that is not finite, which `JSONEncoder` would
    /// refuse later, where nobody sees it.
    public init?(temperatureCelsius: Double, capturedAt: Date, subject: Subject) {
        guard temperatureCelsius.isFinite else { return nil }
        self.temperatureCelsius = temperatureCelsius
        self.capturedAt = capturedAt
        self.subject = subject
        schemaVersion = Self.currentSchemaVersion
    }

    /// How long ago this reading was taken, and zero for a provider whose clock
    /// is ahead of the device's.
    public func age(asOf now: Date = .now) -> TimeInterval {
        max(0, now.timeIntervalSince(capturedAt))
    }

    public var expiresAt: Date {
        capturedAt.addingTimeInterval(Self.maximumAge)
    }

    public func isExpired(asOf now: Date = .now) -> Bool {
        age(asOf: now) >= Self.maximumAge
    }

    /// Whether a widget drawing the trail `hikeID` may draw this reading beside
    /// it. Not one about the hiker, even taken on that trail: once a hiker is on
    /// a selected trail, the app follows them under the trail's own ID.
    public func isAbout(trail hikeID: UUID) -> Bool {
        subject == .trail(hikeID: hikeID)
    }

    /// Whether a widget a recording has taken over may draw this reading.
    /// Anything else in the file is a trail or a place looked at before the
    /// recording began.
    public var isAboutHiker: Bool {
        subject == .hiker
    }

    /// What the widget draws: the shortest spelling the locale accepts, a bare
    /// `54°` or `12 °C`. The rounding is ``WidgetFormat``'s, as the badge's is.
    public func formatted(locale: Locale = .autoupdatingCurrent) -> String {
        WidgetFormat.temperature(celsius: temperatureCelsius, width: .narrow, locale: locale)
    }

    /// The same with its unit spelled out, for VoiceOver.
    public func spoken(locale: Locale = .autoupdatingCurrent) -> String {
        WidgetFormat.temperature(celsius: temperatureCelsius, width: .wide, locale: locale)
    }
}
