//
//  TrailDraftStore.swift
//  OpenHikes
//
//  Reading and writing the one ``TrailDraftRecord``. There is exactly one
//  draft row, and this type is what holds that.
//
//  A failed read or write is logged and not shown: the line is still in
//  ``TrailDraft``, and an alert would only interrupt the drawing. But a read
//  that threw is never answered as an empty store to a caller that writes,
//  which would add a second row beside the first.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// What was left half-drawn. The resolved leg shapes are left out, because the
/// router answers them again. The chosen ways are kept, because it cannot
/// (``TrailLegChoice``).
///
/// **No field has a default.** One left out has to fail to compile, or that
/// part of the drawing is lost at the next launch with nothing said.
nonisolated struct StoredTrailDraft: Equatable, Sendable {
    var waypoints: [TrailWaypoint]
    /// What was marked along it.
    var places: [TrailPlace]
    var snapsToPaths: Bool
    var travelMode: TrailTravelMode
    var startIsOpen: Bool
    /// See ``TrailDraft/chosenLegs``.
    var chosenLegs: [TrailLegChoice]
    /// See ``TrailDraft/returnsToStart``.
    var returnsToStart: Bool

    /// Either on its own is a drawing worth coming back to.
    var isEmpty: Bool { waypoints.isEmpty && places.isEmpty }

    /// No drawing to come back to, with everything as a new draft starts.
    static let nothing = Self(
        waypoints: [],
        places: [],
        snapsToPaths: true,
        travelMode: .hiking,
        startIsOpen: false,
        chosenLegs: [],
        returnsToStart: false
    )
}

extension TrailDraft {
    /// What is written down of this drawing.
    var stored: StoredTrailDraft {
        StoredTrailDraft(
            waypoints: waypoints,
            places: places,
            snapsToPaths: snapsToPaths,
            travelMode: travelMode,
            startIsOpen: startIsOpen,
            chosenLegs: chosenLegs,
            returnsToStart: returnsToStart
        )
    }
}

@MainActor
struct TrailDraftStore {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    /// The stored draft, and empty when nothing has been drawn or the read
    /// failed.
    func load() -> StoredTrailDraft {
        do {
            guard let record = try existingRecord() else { return .nothing }
            // Read only when there is exactly one name per point: a name
            // matched by index to the wrong point is worse than none
            // (``TrailDraftRecord/waypointNames``).
            let names = record.waypointNames.count == record.waypoints.count
                ? record.waypointNames
                : []
            return StoredTrailDraft(
                waypoints: record.waypoints.enumerated().map { index, point in
                    TrailWaypoint(
                        latitude: point.latitude,
                        longitude: point.longitude,
                        name: names.indices.contains(index) ? names[index] : ""
                    )
                },
                places: record.places,
                snapsToPaths: record.snapsToPaths,
                travelMode: record.travelMode,
                startIsOpen: record.startIsOpen,
                chosenLegs: record.chosenLegs,
                returnsToStart: record.returnsToStart
            )
        } catch {
            log("load", error)
            return .nothing
        }
    }

    /// Writes the draft, replacing whatever was there.
    ///
    /// **A read that failed is not an empty store**, and this then writes
    /// nothing: inserting would leave a *second* row, and ``load()`` would
    /// answer with either. Losing one write is the cheaper failure.
    func save(_ draft: StoredTrailDraft) {
        do {
            let existing = try existingRecord()
            let record = existing ?? TrailDraftRecord()
            record.waypoints = draft.waypoints.map(\.routeCoordinate)
            // Always written with the points, so that the two columns cannot
            // come apart.
            record.waypointNames = draft.waypoints.map(\.name)
            record.places = draft.places
            record.snapsToPaths = draft.snapsToPaths
            record.travelMode = draft.travelMode
            record.startIsOpen = draft.startIsOpen
            record.chosenLegs = draft.chosenLegs
            record.returnsToStart = draft.returnsToStart
            if existing == nil { context.insert(record) }
        } catch {
            log("save", error)
            return
        }
        commit("save")
    }

    /// Throws the draft away, row and all.
    func clear() {
        do {
            guard let record = try existingRecord() else { return }
            context.delete(record)
        } catch {
            log("clear", error)
            return
        }
        commit("clear")
    }

    /// The one row, or none. A fetch limit, because ``TrailDraftRecord`` has no
    /// uniqueness constraint. Throws, because "the fetch failed" and "there is
    /// no draft" must differ for the caller that writes.
    private func existingRecord() throws -> TrailDraftRecord? {
        var descriptor = FetchDescriptor<TrailDraftRecord>()
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func commit(_ operation: String) {
        do {
            try context.save()
        } catch {
            log(operation, error)
        }
    }

    private func log(_ operation: String, _ error: any Error) {
        Self.logger.error(
            """
            A trail draft could not be read or written (\(operation, privacy: .public)): \
            \(error.localizedDescription, privacy: .public)
            """
        )
    }
}
