//
//  WeatherPlaceLookup.swift
//  OpenHikes
//
//  When the detail sheet asks where its forecast is from: as it opens, and
//  again when a reading fetched somewhere else lands under it. A trail's
//  reading follows the hiker, and the next can be another town's, in another
//  zone.
//
//  A modifier, so that the key is read by its body and not by the sheet's
//  (*Render isolation, in practice* in `AGENTS.md`), and so that a suite can
//  host the lookup without the sheet, whose credits ask WeatherKit.
//

import SwiftUI

/// What the lookup is keyed on, which moves only when the answer could. Not
/// the badge's subject, whose trail moves with the hiker before its reading
/// does, nor the reading itself, which a fetch at the same spot replaces.
nonisolated struct WeatherPlaceQuestion: Equatable, Sendable {
    let subjectKey: String
    /// The subject the reading on the badge was requested for, or `nil` until
    /// one has landed.
    let readingSource: WeatherSubject?
}

extension View {
    /// Looks up the place `weather`'s reading is for while this view is on
    /// screen.
    func weatherPlaceLookup(_ weather: WeatherManager) -> some View {
        modifier(WeatherPlaceLookup(weather: weather))
    }
}

private struct WeatherPlaceLookup: ViewModifier {
    let weather: WeatherManager

    func body(content: Content) -> some View {
        content.task(id: weather.placeQuestion) { await weather.resolvePlace() }
    }
}
