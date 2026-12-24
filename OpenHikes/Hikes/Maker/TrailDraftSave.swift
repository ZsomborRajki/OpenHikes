//
//  TrailDraftSave.swift
//  OpenHikes
//
//  Turning the drawn line into an ordinary ``Hike``: the row a GPX import
//  writes, with nothing of how it was drawn, by the owner's decision. It
//  needs no *planned* flag, because its line carries no clock and
//  ``LibraryTotals`` counts none without one.
//
//  **Only the places the line passes are kept**, those within
//  ``TrailPlaceAnchor/touchedOffRouteMeters``: a search puts everything it
//  found near the drawing onto it. The rest leave the hike, not the draft,
//  which a refused save leaves as it was. None are with
//  ``TrailPlaceFilter/placesShown`` off.
//
//  **A leg still routing is saved as it stands**, as the straight line on
//  screen.
//
//  **The commit happens before anything is told there is a hike**: selecting
//  it, drawing it and clearing the draft all act on the claim that it is
//  *kept*. It is on the main actor because the draft is. No long snapped
//  trail has been timed; if one holds up the button, ``HikeImport`` has the
//  shape to take.
//

import Foundation
import OpenHikesData
import os
import SwiftData

enum TrailDraftSave {
    nonisolated private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "TrailDraft"
    )

    /// Persists `draft` as a hike under `name`, or answers `nil` when it could
    /// not be kept. A blank name takes the one the placeholder promised
    /// (``HikeTitle/drawn(name:madeOn:)``).
    ///
    /// - Parameter heights: ``TrailDraftElevation/samples``, or `nil`. Applied
    ///   only if they are still about *this* line
    ///   (``RouteHeightSamples/describes(_:)``): a leg can snap while the name
    ///   alert is open.
    /// - Parameter keepingPlaces: the switch beside *Search This Area*.
    static func hike(
        from draft: TrailDraft,
        named name: String,
        into context: ModelContext,
        madeOn date: Date = .now,
        heights: RouteHeightSamples? = nil,
        keepingPlaces: Bool = true,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Hike? {
        let waypoints = draft.waypoints
        // The *Save* button is off below two points.
        guard waypoints.count > 1 else { return nil }

        // Once, because ``TrailDraft/routeCoordinates`` builds thousands of
        // coordinates afresh on every read.
        let route = draft.routeCoordinates
        let hike = Hike(
            // Bounded here, where the name leaves the maker (``HikeTitle``).
            title: HikeTitle.drawn(name: name, madeOn: date),
            distanceMeters: draft.distanceMeters,
            date: date,
            tintHex: Hike.randomTintHex(),
            // The resolved legs, not the points, with whatever heights were
            // read for the line put on every one.
            route: heights?.interpolating(route) ?? route
        )
        context.insert(hike)
        // After the insert, because a relationship needs a hike that is in a
        // context. Before the commit, because a place written later could fail
        // after the hiker was told it worked.
        //
        // Measured against the route being saved, not the draft's ranked rows,
        // which land a moment after an edit and may be about the line before
        // it.
        if keepingPlaces {
            hike.replacePlaces(
                with: TrailPlaceOrder.touched(draft.places, along: route),
                in: context,
                now: date
            )
        }
        do {
            try save(context)
        } catch {
            // The row goes with the refusal, or the *next* save would put it on
            // the list.
            context.delete(hike)
            logger.error(
                """
                A drawn trail could not be saved: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return nil
        }
        return hike
    }
}
