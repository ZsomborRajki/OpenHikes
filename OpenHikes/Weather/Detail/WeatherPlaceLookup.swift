//
//  WeatherPlaceLookup.swift
//  OpenHikes
//
//  When the detail sheet asks where its forecast is from: as it opens, and
//  again whenever a reading fetched somewhere else lands while it stays open.
//
//  A trail's reading follows the hiker — see ``WeatherFocus/hikerMoved(to:)``
//  — so the next fetch can be another town's, and across a border another
//  zone's. The answer about the old place no longer stands for it (see
//  ``WeatherManager/resolvePlace()``), and the sheet used to ask only once,
//  as it opened: left open across the Arizona–Utah line, it drew the hike's
//  name and named its hours, its days and the sun's times in the reader's
//  zone until it was closed and opened again (#1991).
//
//  So the lookup is a `.task(id:)` keyed on ``WeatherPlaceQuestion``, which
//  moves only when the answer could: another subject, or a reading fetched
//  somewhere else. Not on the badge's subject, whose trail moves with the
//  hiker before its reading does, and would spend a geocode on every step
//  before a reading lands; nor on the reading itself, which a fetch where
//  the last one was replaces without moving anything a geocoder could say.
//
//  A modifier rather than a `.task(id:)` written into ``WeatherDetailView``,
//  so the key is read by this modifier's body and by no other (*Render
//  isolation, in practice* in AGENTS.md), and so a suite can host the lookup
//  without the sheet, whose credits ask WeatherKit.
//

import SwiftUI

/// What the detail sheet's place lookup is keyed on: which subject the badge
/// is about, and where the reading drawn for it was fetched — see this
/// file's header and ``WeatherManager/placeQuestion``.
nonisolated struct WeatherPlaceQuestion: Equatable, Sendable {
    /// The badge subject's ``WeatherSubject/key``, which does not move with
    /// the hiker.
    let subjectKey: String
    /// The subject the reading on the badge was requested for, or `nil`
    /// until one has landed: until then the title is all the sheet draws,
    /// and it is asked about once, where the sheet found it.
    let readingSource: WeatherSubject?
}

extension View {
    /// Looks up the place `weather`'s reading is for while this view is on
    /// screen, and again whenever a reading fetched somewhere else lands —
    /// see this file's header.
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
