//
//  WalkToggleButton.swift
//  OpenHikes
//
//  Start, and then Pause, on the trailing edge of a hike detail's navigation
//  bar: the bar is what is still on screen at the sheet's smallest detent.
//
//  A walk also starts on its own (``PendingWalkStart``); this is the way to
//  start one without waiting. End is ``WalkEndButton`` beside it.
//
//  Draws nothing while another trail holds the walk, which ``WalkControls``
//  names, nor while any recording is under way: a hiker walks or records,
//  never both. A view of its own rather than a `.toolbar` closure's contents,
//  reading only the session's coarse properties, so a fix redraws neither
//  this nor the detail around it.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftUI

struct WalkToggleButton: View {
    static let startSymbolName = "play.fill"

    let hike: Hike
    /// `nil` until the detail has built it.
    let line: WalkableLine?
    let session: TrailWalkSession

    /// Whose ``OpenHikesModel/walkEnd`` moves the phase, so that a refusal has
    /// one alert. Optional so a preview without the model draws no Pause.
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    var body: some View {
        Group {
            if session.walkedHikeID == hike.id, let phase = session.phase, let question = appModel?.walkEnd {
                Button(phase.toggleTitle, systemImage: phase.toggleSymbol) { question.togglePhase() }
                    .accessibilityIdentifier("walk-toggle")
            } else if session.walkedHikeID == nil, let line, line.profile.totalDistanceMeters > 0,
                      session.canStartByHand(hike) {
                Button("Start Hike", systemImage: Self.startSymbolName) {
                    // The start's haptic is ``WalkPhaseHaptics``'.
                    session.start(hike: hike, profile: line.profile, revision: line.revision)
                }
                .prominentGlassButtonStyle()
                .accessibilityIdentifier("walk-toggle")
            }
        }
        .tint(hike.tintOpaque)
    }
}

extension TrailWalkPhase {
    var title: String {
        switch self {
        case .following: String(localized: "Hike Active")
        case .paused: String(localized: "Hike Paused")
        }
    }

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
    /// - Returns: the phase the tap asked for when the store refused it, for
    ///   ``WalkPhaseRefusalAlert`` to say so; `nil` when it was written down.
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

/// Says so when a Pause or Resume was not written down. The walk is left as
/// it was, so without this the button would seem to do nothing.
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
