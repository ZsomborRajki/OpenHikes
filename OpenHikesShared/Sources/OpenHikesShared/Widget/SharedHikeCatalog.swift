//
//  SharedHikeCatalog.swift
//  OpenHikesShared
//
//  The hiker's saved trails, in the App Group, for a process with no SwiftData
//  store: the widget's configuration picker, Siri and the watch read this one
//  list.
//
//  It has no routes. Those of three hundred hikes would be megabytes rewritten
//  at every write, and ``SharedStore`` keeps a snapshot for each trail a widget
//  draws.
//
//  It is a copy and can be behind the library: a hike can be offered under its
//  old name, or after it was deleted. So whoever picks from it looks the `id` up
//  in the store before acting on it.
//

import Foundation

/// One saved hike, as a picker row, and as Siri reports it.
public struct SharedHikeSummary: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    /// The hike's display name, which the app has already resolved.
    public let name: String
    public let date: Date
    /// Meters, as a plain `Double`: another binary reads this, and the bytes must
    /// not depend on how Foundation encodes a unit.
    public let distanceMeters: Double
    /// `nil` for a hike whose route carries no usable timestamps. Siri's answer
    /// about the last outing has a walk's active time here, whatever its trail has.
    public let durationSeconds: TimeInterval?

    public init(
        id: UUID,
        name: String,
        date: Date,
        distanceMeters: Double,
        durationSeconds: TimeInterval? = nil
    ) {
        self.id = id
        self.name = name
        self.date = date
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
    }
}

/// Every saved hike, newest first.
public struct SharedHikeCatalog: Codable, Equatable, Sendable {
    /// Newest first, sorted by the writer. ``suggestions(limit:)`` takes its
    /// prefix.
    public let hikes: [SharedHikeSummary]
    /// When the app began the read this was written from, and never when it
    /// ended: a hike sent to the watch and missing from a catalogue read after
    /// the send is gone (``WatchSentHikes/rows(in:)``). Nothing expires by it.
    public let writtenAt: Date

    public init(hikes: [SharedHikeSummary], writtenAt: Date = .now) {
        self.hikes = hikes
        self.writtenAt = writtenAt
    }

    public static let empty = Self(hikes: [], writtenAt: .distantPast)
}

public extension SharedHikeCatalog {
    /// The hikes with these identifiers, in the catalogue's own order.
    func hikes(withIDs identifiers: [UUID]) -> [SharedHikeSummary] {
        let wanted = Set(identifiers)
        return hikes.filter { wanted.contains($0.id) }
    }

    /// The hikes whose names contain `text`, whatever its case and accents.
    ///
    /// Weaker than the app's own `HikeNameMatch`, which this package cannot see:
    /// width is not folded, matches stay newest first, and a blank query is every
    /// hike rather than none.
    func hikes(matching text: String) -> [SharedHikeSummary] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return hikes }
        return hikes.filter { hike in
            hike.name.range(
                of: query,
                options: [.caseInsensitive, .diacriticInsensitive]
            ) != nil
        }
    }

    /// What a picker offers before anything has been typed: the most recent.
    func suggestions(limit: Int) -> [SharedHikeSummary] {
        Array(hikes.prefix(max(0, limit)))
    }
}
