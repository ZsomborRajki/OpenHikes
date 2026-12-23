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

/// What one Save did.
enum TrailDraftSaveOutcome {
    case refused(TrailDraftRefusal)
    case saved(Hike)

    var hike: Hike? {
        guard case .saved(let hike) = self else { return nil }
        return hike
    }
}

/// Why a drawn trail did not become a hike.
enum TrailDraftRefusal: LocalizedError, Equatable, Sendable {
    /// The store refused to keep it. What SwiftData says about that is logged,
    /// not shown: nobody can act on it.
    case notSaved

    var errorDescription: String? {
        switch self {
        case .notSaved: String(localized: "This trail couldn’t be saved.")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        // Says the drawing is still there, because a failed save reads as if it
        // were gone.
        case .notSaved:
            String(localized: "Your drawing wasn’t lost. Check that the device has storage available, then save again.")
        }
    }
}

enum TrailDraftSave {
    nonisolated private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "TrailDraft"
    )

    /// Persists `draft` as a hike under `name`, or says why it could not. A
    /// blank name takes the one the placeholder promised
    /// (``HikeTitle/drawn(name:madeOn:)``).
    ///
    /// - Parameter heights: ``TrailDraftElevation/samples``, or `nil`. Applied
    ///   only if they are still about *this* line
    ///   (``RouteHeightSamples/describes(_:)``): a leg can snap while the name
    ///   alert is open.
    /// - Parameter keepingPlaces: the switch beside *Search This Area*.
    /// - Parameter save: the seam a suite refuses the commit through.
    @discardableResult static func hike(
        from draft: TrailDraft,
        named name: String,
        into context: ModelContext,
        madeOn date: Date = .now,
        heights: RouteHeightSamples? = nil,
        keepingPlaces: Bool = true,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> TrailDraftSaveOutcome {
        let waypoints = draft.waypoints
        // The *Save* button is off below two points.
        guard waypoints.count > 1 else { return .refused(.notSaved) }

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
            return .refused(.notSaved)
        }
        return .saved(hike)
    }
}
