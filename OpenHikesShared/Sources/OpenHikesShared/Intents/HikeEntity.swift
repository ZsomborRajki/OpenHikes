//
//  HikeEntity.swift
//  OpenHikesShared
//
//  A saved hike, as something Siri, Spotlight and the widget's configuration
//  can name. A value, because the system keeps an `AppEntity` long after the
//  `ModelContext` a `Hike` came from is gone.
//
//  It is in this package because the widget's configuration takes one. Its
//  query reads ``SharedHikeCatalog`` in both processes: the widget has no
//  store, and an `@Dependency` nobody registered there traps.
//
//  The catalogue is a copy, so it can be behind the library. Whoever is handed
//  an entity looks its `id` up before acting on it.
//
//  `name` is the hike's `displayTitle`. A rename leaves `title` as the import
//  had it.
//

import AppIntents
#if canImport(CoreSpotlight)
import CoreSpotlight
#endif
import Foundation

public struct HikeEntity: AppEntity {
    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Hike"
    public static let defaultQuery = HikeEntityQuery()

    public let id: UUID
    @Property(title: "Name") public var name: String
    @Property(title: "Date") public var date: Date
    @Property(title: "Distance") public var distance: Measurement<UnitLength>
    /// `nil` for a hike whose route carries no usable timestamps.
    @Property(title: "Duration") public var duration: TimeInterval?

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(Self.subtitle(date: date, distance: distance))"
        )
    }

    /// From the catalogue, which is what the query reads.
    public init(_ summary: SharedHikeSummary) {
        id = summary.id
        name = summary.name
        date = summary.date
        distance = Measurement(value: summary.distanceMeters, unit: .meters)
        duration = summary.durationSeconds
    }

    public init(
        id: UUID,
        name: String,
        date: Date,
        distance: Measurement<UnitLength>,
        duration: TimeInterval? = nil
    ) {
        self.id = id
        self.name = name
        self.date = date
        self.distance = distance
        self.duration = duration
    }

    /// The date and the distance, as under a trail's name elsewhere in the app.
    private static func subtitle(date: Date, distance: Measurement<UnitLength>) -> String {
        let day = date.formatted(date: .abbreviated, time: .omitted)
        let length = distance.formatted(
            .measurement(width: .abbreviated, usage: .road)
        )
        return "\(day) · \(length)"
    }
}

#if canImport(CoreSpotlight)
/// Spotlight indexing. Conditional, because the watchOS SDK has no CoreSpotlight
/// at all; the entity itself is wanted on every platform.
extension HikeEntity: IndexedEntity {}
#endif

/// How the system finds a hike: by identifier, by name, or by asking for
/// something to suggest. `EntityStringQuery` is what matches a spoken name;
/// without it Siri can only offer a list to tap.
public struct HikeEntityQuery: EntityStringQuery {
    /// How many hikes to offer before anything is typed. The most recent ones,
    /// because a hike somebody wants to name is mostly one they did lately.
    public static let suggestionLimit = 10

    public init() {
        // Nothing to hold: the catalogue is read on each call, because the list
        // changes under a query object.
    }

    public func entities(for identifiers: [UUID]) -> [HikeEntity] {
        SharedStore.loadHikeCatalog().hikes(withIDs: identifiers).map(HikeEntity.init)
    }

    public func entities(matching string: String) -> [HikeEntity] {
        SharedStore.loadHikeCatalog().hikes(matching: string).map(HikeEntity.init)
    }

    public func suggestedEntities() -> [HikeEntity] {
        SharedStore
            .loadHikeCatalog()
            .suggestions(limit: Self.suggestionLimit)
            .map(HikeEntity.init)
    }
}
