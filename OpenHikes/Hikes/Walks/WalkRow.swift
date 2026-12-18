//
//  WalkRow.swift
//  OpenHikes
//
//  One walk in a trail's History: when, how much, and how it ended.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

struct WalkRow: View {
    let walk: HikeWalk
    let tint: Color

    var body: some View {
        TrailListRow(
            title: Self.date(walk.startedAt),
            subtitle: subtitle,
            // The drawn line is shorthand — a percent sign, a middle dot and
            // an abbreviated duration — so the row is spoken from words
            // instead. The trail's title is the navigation title above and is
            // not repeated. See ``TrailListRow``.
            spokenSubtitle: spokenSubtitle,
            identifier: "walk-row"
        ) {
            TrailCoverageRing(coverage: TrailCoverage(fraction: walk.coveredFraction, tint: tint))
        }
    }

    private var percent: Int { WidgetFormat.wholePercent(walk.coveredFraction) }

    private var subtitle: String {
        let covered = WidgetFormat.percent(walk.coveredFraction)
        let duration = HikeFormat.duration(walk.activeSeconds)
        return String(localized: "\(covered) hiked · \(duration) · \(Self.outcome(walk.endReason))")
    }

    private var spokenSubtitle: String {
        let duration = HikeFormat.spokenDuration(walk.activeSeconds)
        return String(localized: "\(percent) percent hiked, \(duration), \(Self.outcome(walk.endReason).lowercased())")
    }

    /// The word for how a walk ended. A reason this build does not know reads
    /// as a plain end rather than as a blank.
    static func outcome(_ reason: TrailWalkEndReason?) -> String {
        switch reason {
        case .reachedEnd: String(localized: "Completed")
        case .abandoned: String(localized: "Left open")
        case .recorded: String(localized: "Recorded")
        case .routeChanged: String(localized: "Route changed")
        case .ended, nil: String(localized: "Ended")
        }
    }

    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
