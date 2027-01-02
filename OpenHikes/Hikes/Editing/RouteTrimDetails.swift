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
        let distance = max(0, min(kept, hikeDistanceMeters - lost))
        return StatStrip {
            if picks {
                StatFigure(
                    label: "Stretch",
                    value: HikeFormat.length(kept),
                    spokenValue: HikeFormat.spokenLength(kept)
                )
            } else {
                StatFigure(
                    label: "Distance",
                    value: HikeFormat.length(distance),
                    spokenValue: HikeFormat.spokenLength(distance)
                )
            }
            if let seconds = keptSeconds {
                StatFigure(
                    label: "Duration",
                    value: HikeFormat.duration(seconds),
                    spokenValue: HikeFormat.spokenDuration(seconds)
                )
            }
            if !picks {
                StatFigure(
                    label: "Removed",
                    value: HikeFormat.length(removed),
                    spokenValue: HikeFormat.spokenLength(removed)
                )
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
                    if let leading { offer(leading, at: .start) }
                    if let trailing { offer(trailing, at: .end) }
                }
            }
        }
    }

    private func offer(_ stretch: RouteCarriedEnds.Stretch, at end: RouteTrimHandle) -> some View {
        Button {
            session.takeOff(stretch, at: end)
        } label: {
            PlaceCardActionLabel(
                title: Self.title(HikeFormat.length(stretch.carriedMeters), at: end),
                systemImage: "car"
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.title(HikeFormat.spokenLength(stretch.carriedMeters), at: end))
        .accessibilityIdentifier(end == .start ? "route-trim-remove-start" : "route-trim-remove-end")
    }

    private static func title(_ length: String, at end: RouteTrimHandle) -> String {
        switch end {
        case .start: String(localized: "Remove \(length) at the Start")
        case .end: String(localized: "Remove \(length) at the End")
        }
    }
}
