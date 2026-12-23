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
import os

/// One place the stop search found and the hiker picked.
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

    /// Put down again exactly as it was picked the first time.
    var pick: TrailStopSearchPick {
        TrailStopSearchPick(name: name, coordinate: clCoordinate, subtitle: subtitle)
    }

    /// Whether `other` is this place picked again. By name *and* within a few
    /// metres: two picks of one car park can land a little apart, and two
    /// different huts can share a name.
    func isSamePlace(as other: Self) -> Bool {
        name == other.name
            && RouteGeometry.distanceMeters(from: clCoordinate, to: other.clCoordinate)
            <= Self.samePlaceMeters
    }

    private static let samePlaceMeters: CLLocationDistance = 50
}

/// The recent places, newest first, one entry a place, kept across launches.
/// Held by ``TrailDraftController``, because the sheet that shows the list is
/// torn down between searches.
@MainActor
@Observable
final class TrailStopRecents {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    /// Few enough that the list still fits above the keyboard.
    static let limit = 10

    private(set) var entries: [TrailStopRecent]

    /// Where they are kept, or `nil` for a list that lives only as long as this
    /// object, as in a preview or a suite.
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        entries = defaults.map(Self.load(from:)) ?? []
    }

    nonisolated deinit { /* intentionally empty */ }

    /// Puts a picked place at the top, taking out an older entry for the same
    /// place. Refused for a pick with no name.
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

    /// Forgets the entries at `offsets`: a swipe on a row of the list.
    func remove(atOffsets offsets: IndexSet) {
        let kept = entries.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        guard kept.count != entries.count else { return }
        entries = kept
        save()
    }

    // MARK: - Storage

    private func save() {
        guard let defaults else { return }
        do {
            defaults.set(try JSONEncoder().encode(entries), forKey: SettingsKey.trailStopRecents)
        } catch {
            // The list in memory is right for this launch; the next one starts
            // from whatever was last written.
            Self.logger.error("Could not store the recent stops: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func load(from defaults: UserDefaults) -> [TrailStopRecent] {
        guard let data = defaults.data(forKey: SettingsKey.trailStopRecents) else { return [] }
        do {
            return Array(try JSONDecoder().decode([TrailStopRecent].self, from: data).prefix(limit))
        } catch {
            logger.error("Could not read the recent stops: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }
}
