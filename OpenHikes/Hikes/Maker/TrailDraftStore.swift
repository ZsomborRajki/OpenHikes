//
//  TrailDraftStore.swift
//  OpenHikes
//
//  Reads and writes the one ``TrailDraftRecord``, and holds it to one row.
//
//  A failed read or write is logged and not shown: the line is still in
//  ``TrailDraft``, and an alert would only interrupt the drawing.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// What was left half-drawn. Of the ways between the points only the chosen
/// ones are kept (``TrailLegChoice``).
///
/// **No field has a default.** One left out has to fail to compile, or that
/// part of the drawing is lost at the next launch with nothing said.
nonisolated struct StoredTrailDraft: Equatable, Sendable {
    var waypoints: [TrailWaypoint]
    var places: [TrailPlace]
    var snapsToPaths: Bool
    var travelMode: TrailTravelMode
    var startIsOpen: Bool
    var chosenLegs: [TrailLegChoice]
    var returnsToStart: Bool
}

extension TrailDraft {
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

    /// The drawing to come back to, be it points or places alone. `nil` too when
    /// the read failed.
    func load() -> StoredTrailDraft? {
        do {
            guard let record = try existingRecord(),
                  !record.waypoints.isEmpty || !record.places.isEmpty else { return nil }
            // Read only when there is exactly one name per point: see
            // ``TrailDraftRecord/waypointNames``.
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
            return nil
        }
    }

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

    /// A fetch limit, because ``TrailDraftRecord`` has no uniqueness
    /// constraint. Throws, because a fetch that failed is not an empty store to
    /// ``save(_:)``.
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
