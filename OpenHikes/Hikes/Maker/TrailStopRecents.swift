//
//  TrailStopRecents.swift
//  OpenHikes
//
//  The places a hiker has picked out of the stop search before, offered again
//  before they type anything, as in Apple Maps' *Recents*.
//
//  Kept are places the search *resolved*: not a query, not a suggestion
//  nobody picked, and not a *My Location* pick, which names nothing. On this
//  device only (``SettingsKey/trailStopRecents``), never synced.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData

nonisolated struct TrailStopRecent: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    var name: String
    /// The address line the suggestion carried, or empty for none.
    var subtitle: String
    var latitude: Double
    var longitude: Double

    init(name: String, subtitle: String, latitude: Double, longitude: Double, id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.latitude = latitude
        self.longitude = longitude
    }

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var pick: TrailStopSearchPick {
        TrailStopSearchPick(name: name, coordinate: clCoordinate, subtitle: subtitle)
    }

    /// By name *and* within a few metres: two picks of one car park can land a
    /// little apart, and two different huts can share a name.
    func isSamePlace(as other: Self) -> Bool {
        name == other.name
            && RouteGeometry.distanceMeters(from: clCoordinate, to: other.clCoordinate)
            <= Self.samePlaceMeters
    }

    private static let samePlaceMeters: CLLocationDistance = 50
}

/// Newest first, one entry a place. Held by ``TrailDraftController``, because
/// the sheet that shows the list is torn down between searches.
@MainActor
@Observable
final class TrailStopRecents {
    /// Few enough that the list still fits above the keyboard.
    static let limit = 10

    private(set) var entries: [TrailStopRecent]

    /// `nil` for a list that lives only as long as this object.
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        entries = defaults.map(Self.load(from:)) ?? []
    }

    /// Takes out an older entry for the same place. Refused for a pick with no
    /// name.
    func record(_ pick: TrailStopSearchPick) {
        guard !pick.name.isEmpty else { return }
        let recent = TrailStopRecent(
            name: pick.name,
            subtitle: pick.subtitle,
            latitude: pick.latitude,
            longitude: pick.longitude
        )
        var updated = entries.filter { !$0.isSamePlace(as: recent) }
        updated.insert(recent, at: 0)
        if updated.count > Self.limit { updated.removeLast(updated.count - Self.limit) }
        entries = updated
        save()
    }

    func remove(atOffsets offsets: IndexSet) {
        let kept = entries.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        guard kept.count != entries.count else { return }
        entries = kept
        save()
    }

    // MARK: - Storage

    private func save() {
        defaults?.setJSON(entries, forKey: SettingsKey.trailStopRecents)
    }

    private static func load(from defaults: UserDefaults) -> [TrailStopRecent] {
        let stored = defaults.json([TrailStopRecent].self, forKey: SettingsKey.trailStopRecents) ?? []
        return Array(stored.prefix(limit))
    }
}
