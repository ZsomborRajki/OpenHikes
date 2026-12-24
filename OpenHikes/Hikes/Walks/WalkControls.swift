//
//  WalkControls.swift
//  OpenHikes
//
//  The walk under way, under the progress bar of the hike being walked: its
//  phase and clock. On any *other* trail's detail it draws a notice naming
//  the walk instead.
//
//  Reads the session's coarse properties and nothing that moves per fix.
//  `walk-phase` and `walk-controls` are distinct from the recording's
//  identifiers on purpose, as are the button titles: a test looking for the
//  recording's *Stop* must never find the walk's End.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftUI

struct WalkControls: View {
    let hike: Hike
    let session: TrailWalkSession
    let onOpenWalk: (HikeWalk) -> Void

    var body: some View {
        Group {
            if session.walkedHikeID == hike.id, let phase = session.phase {
                WalkPhaseRow(session: session, phase: phase, tint: hike.tintOpaque)
            } else if session.walkedHikeID != nil {
                Text("A hike is in progress on \(session.walkedHikeTitle). End it there to hike this trail.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("walk-notice")
                    // A walk of a hike deleted on another device keeps no
                    // trail from being walked.
                    .task { await session.discardWalkIfHikeGone() }
            }
        }
        // A walk that reached the end on its own has no tap to push its summary
        // from. A tapped End opens its own through ``ActivityEnding``.
        .onChange(of: session.lastEndedWalk) { _, ended in
            guard let ended, ended.hikeID == hike.id, ended.endReason == .reachedEnd else { return }
            // The one ending nobody asked for, felt without taking the phone
            // out.
            HapticMoment.walkSaved.play()
            onOpenWalk(ended)
        }
        // The beginning and the middle are felt at the root: see
        // ``WalkPhaseHaptics``.
    }
}

/// The dot is a color, so the word beside it is spoken. The clock ticks by
/// itself with no body run for it (``ActivityClock``).
private struct WalkPhaseRow: View {
    let session: TrailWalkSession
    let phase: TrailWalkPhase
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(phase == .following ? tint : Color.secondary)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(phase.title)
                .font(.headline)
            Spacer()
            ActivityClock(elapsed: session.activeSeconds(), isRunning: phase == .following)
                .font(.headline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("walk-phase")
    }
}

/// A trail's bar: Start, then Pause or Resume and End beside the walk's phase
/// and clock.
struct WalkBar: ToolbarContent {
    let hike: Hike
    let line: WalkableLine?
    let session: TrailWalkSession

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            WalkBarTitle(hike: hike, session: session)
        }
        ToolbarItem(placement: .topBarTrailing) {
            WalkToggleButton(hike: hike, line: line, session: session)
        }
        ToolbarItem(placement: .topBarTrailing) {
            WalkEndButton(hike: hike, session: session)
        }
    }
}

/// The middle of the trail's bar: its name, or the walk's phase and clock
/// while it is the one being walked. The bar is all a hiker sees at the
/// sheet's smallest detent.
///
/// A view of its own, because a `.toolbar` closure is inlined into the
/// screen's body, which reads no walk.
struct WalkBarTitle: View {
    let hike: Hike
    let session: TrailWalkSession

    var body: some View {
        if session.walkedHikeID == hike.id, let phase = session.phase {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(phase == .following ? Color.accentColor : Color.secondary)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(phase.title)
                        .font(.subheadline.weight(.semibold))
                }
                // Read when the phase moves, and ticking by itself between.
                ActivityClock(elapsed: session.activeSeconds(), isRunning: phase == .following)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("walk-bar-status")
        } else {
            // What the bar says without this item.
            Text(hike.displayTitle)
                .font(.headline)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// End, in the walked trail's bar. It asks through ``WalkEndQuestion``, as
/// the map's capsule does.
struct WalkEndButton: View {
    let hike: Hike
    let session: TrailWalkSession

    /// Optional so a preview without the model draws no End.
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    var body: some View {
        if session.walkedHikeID == hike.id, session.phase != nil, let question = appModel?.walkEnd {
            Button("End and Save Hike", systemImage: "stop.fill") { question.ask() }
                .prominentGlassButtonStyle()
                .tint(.red)
                .accessibilityIdentifier("walk-controls")
        }
    }
}
