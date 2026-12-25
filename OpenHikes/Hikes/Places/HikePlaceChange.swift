//
//  HikePlaceChange.swift
//  OpenHikes
//
//  Adding, editing and removing one of a saved hike's places by hand.
//
//  Every change is saved before it answers, because a place that is only
//  pending is gone at the next launch. When the store refuses, the change is
//  undone and the screen stays up with what the hiker entered. Undone by hand
//  and never through `ModelContext.rollback()`, which would discard every other
//  pending edit in the shared main context.
//

import OpenHikesData
import os
import SwiftData
import SwiftUI

enum HikePlaceRefusal: LocalizedError, Equatable {
    case notAdded
    case notEdited
    case notRemoved

    var errorDescription: String? {
        switch self {
        case .notAdded: String(localized: "This place couldn’t be added.")
        case .notEdited: String(localized: "Your changes to this place couldn’t be saved.")
        case .notRemoved: String(localized: "This place couldn’t be removed.")
        }
    }

    // Says what was entered is still there, because a failed save reads as if
    // it were gone.
    var recoverySuggestion: String? {
        switch self {
        case .notAdded, .notEdited:
            String(
                localized: "What you entered wasn’t lost. Check that the device has storage available, then try again."
            )
        case .notRemoved:
            String(localized: "Check that the device has storage available, then try again.")
        }
    }
}

@MainActor
enum HikePlaceChange {
    typealias Save = (ModelContext) throws -> Void

    private static let logger = Logger(subsystem: "OpenHikes", category: "Places")

    /// Puts `place` on `hike` and saves it. `false`, with nothing saved, for an
    /// OpenStreetMap element the hike already has. A refused save takes the row
    /// back out, so trying again cannot add the place twice.
    @discardableResult static func add(
        _ place: TrailPlace,
        to hike: Hike,
        in context: ModelContext,
        save: Save = { try $0.save() }
    ) throws(HikePlaceRefusal) -> Bool {
        guard hike.addPlace(place, in: context) else { return false }
        do {
            try save(context)
        } catch {
            // A row's id is its place's.
            let inserted = hike.trailPoints?.first { $0.id == place.id }
            hike.trailPoints?.removeAll { $0.id == place.id }
            if let inserted { context.delete(inserted) }
            logger.error("A place could not be added: \(error.localizedDescription, privacy: .public)")
            throw .notAdded
        }
        return true
    }

    /// Changes what `draft` changed of one of the hiker's own places and saves
    /// it: see ``Hike/editPlace(id:name:symbolID:note:)``. A refused save writes
    /// back that and no more, from the columns, because a kind only a later
    /// build knows reads as none.
    static func edit(
        id: UUID,
        on hike: Hike,
        to draft: HikePlaceDraft,
        in context: ModelContext,
        save: Save = { try $0.save() }
    ) throws(HikePlaceRefusal) {
        guard let row = hike.trailPoints?.first(where: { $0.id == id }) else { return }
        let before = (
            name: draft.changedName.map { _ in row.name },
            symbolID: draft.changedSymbolID.map { _ in row.symbolID },
            note: draft.changedNote.map { _ in row.note }
        )
        guard hike.editPlace(
            id: id,
            name: draft.changedName,
            symbolID: draft.changedSymbolID,
            note: draft.changedNote
        ), row.hasChanges else { return }
        do {
            try save(context)
        } catch {
            row.apply(name: before.name, symbolID: before.symbolID, note: before.note)
            logger.error("A place could not be edited: \(error.localizedDescription, privacy: .public)")
            throw .notEdited
        }
    }

    /// Takes one place off `hike` and saves it: see
    /// ``Hike/removePlace(id:in:)``. A refused save puts the place back and
    /// files the same photographs under it again.
    static func remove(
        id: UUID,
        from hike: Hike,
        in context: ModelContext,
        save: Save = { try $0.save() }
    ) throws(HikePlaceRefusal) {
        guard let row = hike.trailPoints?.first(where: { $0.id == id }) else { return }
        let place = row.place
        let createdAt = row.createdAt
        let filed = Set(hike.photos.filter { $0.placeID == id }.map(\.id))
        hike.removePlace(id: id, in: context)
        do {
            try save(context)
        } catch {
            // A new row, because one deleted from a context cannot be taken
            // back into it. The deleted one goes at the next save, and this
            // one, with the same id, stays.
            let restored = TrailPoint(hikeID: hike.id, place: place, createdAt: createdAt)
            context.insert(restored)
            hike.trailPoints = (hike.trailPoints ?? []) + [restored]
            if !filed.isEmpty {
                // One assignment, for the reason `unfilePhotos` gives.
                hike.photos = hike.photos.map { photo in
                    guard filed.contains(photo.id) else { return photo }
                    var refiled = photo
                    refiled.placeID = id
                    return refiled
                }
            }
            logger.error("A place could not be removed: \(error.localizedDescription, privacy: .public)")
            throw .notRemoved
        }
    }
}

extension View {
    /// The alert for a place change the store refused. The screen under it is
    /// still up, so trying again is the retry.
    func hikePlaceRefusalAlert(_ refusal: Binding<HikePlaceRefusal?>) -> some View {
        alert(
            isPresented: refusal.isPresent(),
            error: refusal.wrappedValue
        ) {
            Button("OK", role: .cancel) { /* dismisses */ }
        }
    }
}
