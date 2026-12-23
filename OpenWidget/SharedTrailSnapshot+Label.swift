// The widget’s sentences are extracted into its own catalog.

import Foundation
import OpenHikesShared

nonisolated extension SharedTrailSnapshot {
    /// "62% · 1.4 mi left" while a live fix is on the trail, otherwise just the
    /// trail's total length.
    ///
    /// During a walk the percentage is coverage and the caption says *hiked*, so
    /// that the way back reads "50% hiked · 0.2 km left" and not a contradiction.
    /// The distance is to the end the walk is going for
    /// (``SharedTrailSnapshot/Walk/metersLeft``). A paused walk says so first,
    /// because it changes what the number means.
    var statusText: String {
        progressStatusText ?? WidgetFormat.length(meters: totalDistanceMeters)
    }

    /// The half of ``statusText`` that says where the walk stands, and `nil`
    /// when nobody is on the trail. For the Home Screen widget, which draws the
    /// length as a chip (``TrailWidgetSpeech``).
    var progressStatusText: String? {
        if let walk {
            // A key of its own, because Spanish agrees "hiked" with what was
            // hiked: «1,4 km recorridos» for the distance the Live Activity
            // speaks under `%@ hiked`, «62 % recorrido» for this.
            let percent = WidgetFormat.percent(walk.coveredFraction)
            let covered = String(localized: "walk.percentHiked", defaultValue: "\(percent) hiked")
            let prefix = walk.state == .paused ? String(localized: "Paused · ") : ""
            guard let remainingDistanceMeters else { return prefix + covered }
            let remaining = WidgetFormat.length(meters: remainingDistanceMeters)
            return String(localized: "\(prefix)\(covered) · \(remaining) left")
        }
        guard let fractionComplete, let remainingDistanceMeters else { return nil }
        let remaining = WidgetFormat.length(meters: remainingDistanceMeters)
        return String(localized: "\(WidgetFormat.percent(fractionComplete)) · \(remaining) left")
    }
}
