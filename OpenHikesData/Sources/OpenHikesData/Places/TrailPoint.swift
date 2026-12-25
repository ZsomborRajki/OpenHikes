//
//  TrailPoint.swift
//  OpenHikesData
//
//  One marked place, kept with the hike it belongs to: the mirrored row of a
//  ``TrailPlace``. All of a place fits in its record, so it reaches a second
//  device complete.
//
//  **The columns are append-only.** A mirrored schema never lets one change
//  type or go away, which is why ``TrailPoint/symbolID`` is a string, and why
//  an id this build cannot read means *no symbol* and never a failure.
//

import Foundation
import SwiftData

@Model
public final class TrailPoint {
    /// `#Index` and not `#Unique`: mirroring forbids a uniqueness constraint.
    #Index<TrailPoint>([\.id], [\.hikeID])

    // Every non-optional column needs its inline default: see ``Hike``.

    public var id = UUID()
    /// The host's id, by value, beside the relationship: a query that filters
    /// on a column is not invalidated by a write to the hike's own row.
    public var hikeID = UUID()
    /// The host. Optional and inversed, as CloudKit mirroring requires.
    public var hike: Hike?
    public var latitude: Double = 0
    public var longitude: Double = 0
    /// What the hiker called it, or empty: see ``TrailPlace/name``.
    public var name: String = ""
    /// ``TrailPlaceSymbol`` by raw value, or empty for a place that claims
    /// nothing. Not optional, or *unset* and *unstated* would be two spellings
    /// of one answer.
    public var symbolID: String = ""
    public var note: String = ""
    /// `node`, `way` or `relation` for a place that came from OpenStreetMap, or
    /// empty for one a hiker made: see ``TrailPlace/osm``.
    public var osmElementType: String = ""
    /// The element's id, `0` alongside an empty ``osmElementType``.
    public var osmElementID: Int64 = 0
    /// What OpenStreetMap said about the place when it was found: a few short
    /// strings, so a value column.
    public var osmFacts: [TrailPlaceFact] = []
    /// The Wikidata item OpenStreetMap linked the place to when it was found:
    /// see ``TrailPlaceOSM/wikidata``.
    ///
    /// Optional, unlike the element's own columns: it was added after they were
    /// deployed, and `nil` is what every row saved before it reads as.
    public var osmWikidata: String?
    /// When it was marked. Nothing else can say so later, so a refused removal
    /// puts it back too.
    public var createdAt = Date.distantPast

    public init(hikeID: UUID, place: TrailPlace, createdAt: Date = .now) {
        self.hikeID = hikeID
        id = place.id
        latitude = place.latitude
        longitude = place.longitude
        name = place.name
        symbolID = place.symbol?.rawValue ?? ""
        note = place.note
        osmElementType = place.osm?.elementType ?? ""
        osmElementID = place.osm?.elementID ?? 0
        osmFacts = place.osm?.facts ?? []
        osmWikidata = place.osm?.wikidata
        self.createdAt = createdAt
    }
}

extension TrailPoint {
    public var place: TrailPlace {
        TrailPlace(
            latitude: latitude,
            longitude: longitude,
            name: name,
            symbol: TrailPlaceSymbol.named(symbolID),
            note: note,
            osm: osm,
            id: id
        )
    }

    /// The OpenStreetMap element this place is, or `nil` for one a hiker made.
    /// The columns are read as input, because another device may have written
    /// them.
    private var osm: TrailPlaceOSM? {
        guard TrailPlaceOSM.elementTypes.contains(osmElementType), osmElementID > 0 else { return nil }
        return TrailPlaceOSM(
            elementType: osmElementType,
            elementID: osmElementID,
            facts: osmFacts,
            wikidata: TrailPlaceOSM.wikidataItem(fromTag: osmWikidata)
        )
    }

    /// Writes the three columns a hiker may change about a place they made, and
    /// leaves one given as `nil`: see ``Hike/editPlace(id:name:symbolID:note:)``
    /// for who may.
    public func apply(name: String?, symbolID: String?, note: String?) {
        if let name, self.name != name { self.name = name }
        if let symbolID, self.symbolID != symbolID { self.symbolID = symbolID }
        if let note, self.note != note { self.note = note }
    }
}

extension Hike {
    /// This hike's marked places, in the order they are met along its route.
    /// Sorted when read and never by a stored rank, because an edited line
    /// moves a place without anything having been written.
    ///
    /// Empty for a hike that has been deleted or detached: a screen can draw
    /// once more after the delete, and ``Hike/route`` traps when it is faulted
    /// in off a deleted row. See ``Hike/isAttached``.
    public var orderedPlaces: [TrailPlaceRow] {
        guard isAttached else { return [] }
        return TrailPlaceOrder.ordered(places, along: route)
    }

    /// This hike's places in the order they were marked, and by id where one
    /// moment marked several, as an import does: the relationship has no order.
    /// Sorted on every read. Empty for a hike that has been deleted or
    /// detached.
    public var places: [TrailPlace] {
        guard isAttached else { return [] }
        return (trailPoints ?? [])
            .map { (createdAt: $0.createdAt, place: $0.place) }
            .sorted { ($0.createdAt, $0.place.id) < ($1.createdAt, $1.place.id) }
            .map(\.place)
    }

    /// Replaces this hike's places with `places`: what a save and an import do.
    /// The rows that go are deleted here, because the cascade fires only when
    /// the hike goes.
    ///
    /// An unchanged place keeps its row. Inserting it again would be a CloudKit
    /// delete and insert for every place at every edit, and would restamp its
    /// ``TrailPoint/createdAt``.
    public func replacePlaces(with places: [TrailPlace], in context: ModelContext, now: Date = .now) {
        let wanted = Set(places)
        var kept: [TrailPoint] = []
        for existing in trailPoints ?? [] {
            if wanted.contains(existing.place) {
                kept.append(existing)
            } else {
                context.delete(existing)
            }
        }
        let keptIDs = Set(kept.map(\.id))
        let added = places.filter { !keptIDs.contains($0.id) }.map { place in
            TrailPoint(hikeID: id, place: place, createdAt: now)
        }
        // Inserted before they are related: a relationship assigned to a row
        // that is in no context has nowhere to put it.
        for row in added { context.insert(row) }
        trailPoints = kept + added
    }

    /// Adds one place a hiker chose, answering whether it went in. A place near
    /// one already held goes in too, because the hiker meant both. Only the
    /// same OpenStreetMap element twice is refused.
    @discardableResult public func addPlace(_ place: TrailPlace, in context: ModelContext, now: Date = .now) -> Bool {
        if Self.isSameElement(place, asAnyOf: places) { return false }
        let row = TrailPoint(hikeID: id, place: place, createdAt: now)
        context.insert(row)
        trailPoints = (trailPoints ?? []) + [row]
        return true
    }

    /// Whether `place` is an OpenStreetMap element one of `others` already is.
    /// Never true of a place the hiker made.
    private static func isSameElement(_ place: TrailPlace, asAnyOf others: [TrailPlace]) -> Bool {
        guard let osm = place.osm else { return false }
        return others.contains { $0.osm.map(osm.isSameElement(as:)) == true }
    }

    /// Renames, re-kinds and re-describes one of the hiker's own places, as far
    /// as each is given, answering whether this hike has it. Refuses a place
    /// from OpenStreetMap: see ``TrailPlace/isHikersOwn``.
    ///
    /// - Parameter symbolID: As ``TrailPoint/symbolID`` has it, so empty takes
    ///   the kind off.
    @discardableResult public func editPlace(
        id: UUID,
        name: String?,
        symbolID: String?,
        note: String?
    ) -> Bool {
        guard let row = trailPoints?.first(where: { $0.id == id }), row.place.isHikersOwn else { return false }
        row.apply(
            name: name.map { BoundedText.boundedOrEmpty($0, to: .title) },
            symbolID: symbolID,
            note: note.map { BoundedText.boundedOrEmpty($0, to: .notes) }
        )
        return true
    }

    /// Takes one place off this hike. The photographs filed under it go back
    /// into the hike's gallery and are never deleted.
    public func removePlace(id: UUID, in context: ModelContext) {
        guard let row = trailPoints?.first(where: { $0.id == id }) else { return }
        trailPoints?.removeAll { $0.id == id }
        context.delete(row)
        unfilePhotos(fromPlace: id)
    }
}
