//
//  Hike+Naming.swift
//  OpenHikesData
//
//  What a hike is called and how long it is, read the same way by the app,
//  the library's orders and anything else that has a `Hike` in hand. The
//  colours drawn for it stay in the app beside SwiftUI — see
//  `Hike+Presentation.swift`.
//

import Foundation

public extension Hike {
    /// The name shown everywhere in the UI. Returns ``customName`` when the
    /// user has set one, otherwise falls back to the original ``title``.
    ///
    /// `nonisolated`, because it reads nothing but two of the model's own
    /// columns, and the widget's background match reads it off the main actor
    /// from a context of its own — see ``HikeRouteInput``.
    nonisolated var displayTitle: String {
        if let customName, !customName.isEmpty { return customName }
        return title
    }

    /// `nonisolated` for the same reason: the intents' library read builds a
    /// report of every hike from a context of its own, off the main actor.
    nonisolated var distance: Measurement<UnitLength> {
        Measurement(value: distanceMeters, unit: .meters)
    }

    /// The stored line pattern as the map and the picker use it. An id no build
    /// recognises resolves to the default, so the route is always drawable.
    var routeLinePattern: RouteLinePattern {
        get { RouteLinePattern(storedID: routeLinePatternID) }
        set { routeLinePatternID = newValue.rawValue }
    }

    /// The tint a hike has when nothing chose one for it.
    nonisolated static let defaultTintHex = "#1B7F3B"

    /// "5.2 km · Jun 12, 2026" — length and record/import date.
    var subtitle: String {
        "\(HikeFormat.length(distanceMeters)) · \(day)"
    }

    /// ``subtitle`` as VoiceOver is given it, with the unit in words.
    var spokenSubtitle: String {
        "\(HikeFormat.spokenLength(distanceMeters)), \(day)"
    }

    private var day: String { date.formatted(date: .abbreviated, time: .omitted) }
}
