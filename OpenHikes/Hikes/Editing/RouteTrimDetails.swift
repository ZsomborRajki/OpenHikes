//
//  RouteTrimDetails.swift
//  OpenHikes
//
//  What *Edit Route* says under its chart: what a save would leave, and the
//  stretches it offers to take off. Each a view of its own, because each reads
//  the cuts, which move at drag frequency.
//

import OpenHikesData
import SwiftUI

/// What the hike would be with the cuts where they stand.
struct RouteTrimFigures: View {
    let session: RouteTrimSession
    /// ``Hike/distanceMeters`` as it is now. As ``RouteEditSave`` does, what
    /// is cut is taken off this figure rather than the kept line measured
    /// again.
    let hikeDistanceMeters: Double

    var body: some View {
        // An answer changed is a new whole line, of another length.
        _ = session.lineRevision
        let total = session.totalMeters
        let kept = max(session.endMeters - session.startMeters, 0)
        let removed = max(total - kept, 0)
        let lost = session.currentLengthMeters - kept
        // Picking a stretch out, the figures are the stretch's: nothing is
        // removed.
        let picks = session.isSelectingStretch
        return StatStrip {
            if picks {
                StatFigure(label: "Stretch", value: RouteTrimFormat.length(kept))
            } else {
                StatFigure(
                    label: "Distance",
                    value: RouteTrimFormat.length(max(0, min(kept, hikeDistanceMeters - lost)))
                )
            }
            if let seconds = keptSeconds {
                StatFigure(label: "Duration", value: HikeFormat.duration(seconds))
            }
            if !picks {
                StatFigure(label: "Removed", value: RouteTrimFormat.length(removed))
            }
        }
        .accessibilityIdentifier("route-trim-figures")
    }

    /// The kept line's first moment to its last, as a hike's *Duration* is, or
    /// `nil` for a line with no clock.
    private var keptSeconds: TimeInterval? {
        guard let began = session.timestamp(of: .start),
              let ended = session.timestamp(of: .end),
              ended > began
        else { return nil }
        return ended.timeIntervalSince(began)
    }
}

/// The ends that were not walked (``RouteCarriedEnds``), each with the tap
/// that takes it off. Not drawn once a cut stands at or inside one.
struct RouteTrimOffers: View {
    let session: RouteTrimSession

    var body: some View {
        // A new line has its own ends.
        _ = session.lineRevision
        let ends = session.line?.carriedEnds ?? RouteCarriedEnds()
        // Not while the handles pick a stretch out: they are not cuts then.
        let offers = !session.isSelectingStretch
        let leading = ends.leading.flatMap { offers && !session.hasTakenOff($0, at: .start) ? $0 : nil }
        let trailing = ends.trailing.flatMap { offers && !session.hasTakenOff($0, at: .end) ? $0 : nil }
        return Group {
            if leading != nil || trailing != nil {
                PlaceCardList(title: String(localized: "Not on Foot")) {
                    if let leading {
                        offer(
                            String(localized: "Remove \(RouteTrimFormat.length(leading.carriedMeters)) at the Start"),
                            identifier: "route-trim-remove-start"
                        ) {
                            session.takeOff(leading, at: .start)
                        }
                    }
                    if let trailing {
                        offer(
                            String(localized: "Remove \(RouteTrimFormat.length(trailing.carriedMeters)) at the End"),
                            identifier: "route-trim-remove-end"
                        ) {
                            session.takeOff(trailing, at: .end)
                        }
                    }
                }
            }
        }
    }

    private func offer(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PlaceCardActionLabel(title: title, systemImage: "car")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}
