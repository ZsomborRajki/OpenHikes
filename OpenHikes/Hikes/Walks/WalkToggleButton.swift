//
//  WalkToggleButton.swift
//  OpenHikes
//
//  Start, and then Pause, on the trailing edge of a hike detail's navigation
//  bar. In the bar rather than on the title row below it because the bar is
//  what is still on screen with the sheet squashed to its smallest detent,
//  which is where a hiker who has put the phone away and wants the map leaves
//  it — and from there the title row is out of reach.
//
//  A walk also starts on its own, once matched fixes on a trail with Follow
//  This Trail on show the hiker moving along it — see ``PendingWalkStart``.
//  This is the way to start one without waiting for that: before the hiker
//  is on the route, with following off, or straight after an End or a saved
//  recording. Once a walk is under way on this trail it is its Pause and
//  Resume — the only one there is. ``WalkControls`` further down carries the
//  phase, the clock and End and Save Hike, and no second Pause (#679).
//
//  Draws nothing while another trail holds the walk — ``WalkControls`` names
//  that one instead — nor while a recording is under way, on any trail: a
//  hiker walks or records, never both. Reads only the session's coarse properties, like ``WalkControls``,
//  and is its own view rather than a `.toolbar` closure's contents, so a
//  fix that extends coverage redraws neither this nor the detail around it.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftUI

struct WalkToggleButton: View {
    let hike: Hike
    /// `nil` until the detail has built it: there is no route to walk until
    /// then.
    let line: WalkableLine?
    let session: TrailWalkSession

    /// Whose ``OpenHikesModel/walkEnd`` moves the phase, as the map's capsule
    /// does, so that a refusal has one alert. Optional so a preview without
    /// the model draws no Pause.
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    var body: some View {
        Group {
            if session.walkedHikeID == hike.id, let phase = session.phase, let question = appModel?.walkEnd {
                Button(phase.toggleTitle, systemImage: phase.toggleSymbol) { question.togglePhase() }
                    .accessibilityIdentifier("walk-toggle")
            } else if session.walkedHikeID == nil, let line, line.profile.totalDistanceMeters > 0,
                      session.canStartByHand(hike) {
                Button("Start Hike", systemImage: "play.fill") {
                    // The start's haptic is the phase moving, answered by
                    // ``WalkControls`` for this hike — not played here too.
                    session.start(hike: hike, profile: line.profile, revision: line.revision)
                }
                // Tinted glass in the bar, as the call to action it is; once
                // started the bar's own plain glass is enough.
                .prominentGlassButtonStyle()
                .accessibilityIdentifier("walk-toggle")
            }
        }
        .tint(hike.tintOpaque)
    }
}

extension TrailWalkPhase {
    /// The phase itself, as every readout of a walk words it.
    var title: String {
        switch self {
        case .following: String(localized: "Hike Active")
        case .paused: String(localized: "Hike Paused")
        }
    }

    /// The Pause or Resume a walk in this phase offers.
    var toggleTitle: LocalizedStringKey {
        switch self {
        case .following: "Pause Hike"
        case .paused: "Resume Hike"
        }
    }

    var toggleSymbol: String {
        switch self {
        case .following: "pause.fill"
        case .paused: "play.fill"
        }
    }
}

extension TrailWalkSession {
    /// Pauses a following walk or resumes a paused one — the tap behind
    /// ``WalkEndQuestion/togglePhase()``.
    ///
    /// - Returns: the phase the tap asked for when the store refused it, for
    ///   ``WalkPhaseRefusalAlert`` to say so; `nil` when it was written down.
    ///   A change that *was* written down says nothing here: the phase moved,
    ///   and ``WalkPhaseHaptics`` has already answered it.
    func togglePhase(from phase: TrailWalkPhase) -> TrailWalkPhase? {
        let changed = switch phase {
        case .following: pause()
        case .paused: resume()
        }
        guard !changed else { return nil }
        HapticMoment.walkFailed.play()
        return phase == .following ? .paused : .following
    }
}

/// Says so when a Pause or Resume was not written down.
///
/// Without it a refused Pause is a button that does nothing: the walk is
/// deliberately left following, because that is what the sidecar still says,
/// and the row above goes on reading Hike Active.
private struct WalkPhaseRefusalAlert: ViewModifier {
    @Binding var refused: TrailWalkPhase?

    func body(content: Content) -> some View {
        content.alert(
            "Could not change this hike",
            isPresented: $refused.isPresent()
        ) {
            Button("OK", role: .cancel) { /* no-op */ }
        } message: {
            Text(
                refused == .paused
                    ? String(localized: """
                        Pausing it could not be saved, so the hike is still under way. \
                        Try pausing it again.
                        """)
                    : String(localized: """
                        Resuming it could not be saved, so the hike is still paused. \
                        Try resuming it again.
                        """)
            )
        }
    }
}

extension View {
    func walkPhaseRefusalAlert(_ refused: Binding<TrailWalkPhase?>) -> some View {
        modifier(WalkPhaseRefusalAlert(refused: refused))
    }
}
