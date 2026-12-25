//
//  WalkHaptics.swift
//  OpenHikes
//
//  What walking a trail feels like, in the recording's vocabulary: a walk's
//  phase answers the shared table, ``HapticMoment/walk(from:to:)``, through
//  the projection below.
//
//  The phase goes to `nil` when a walk ends and does not say how, so it
//  reports the beginning and the middle, and ``TrailWalkEnd/hapticMoment``
//  the end. Neither reports the other's, or a kept walk would be felt twice,
//  once as a discard.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

/// Plays a walk's beginning, its pauses and its resumes, and draws nothing.
/// At the root and only once, because the phase is moved from any screen and
/// from a notification.
struct WalkPhaseHaptics: View {
    let session: TrailWalkSession

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .sensoryFeedback(trigger: session.phase) { old, new in
                hapticFeedback(forWalkPhase: old, to: new)?.feedback
            }
    }
}

/// A walk's phase in the terms the shared table speaks. A function rather
/// than a property on `TrailWalkPhase?`, because `nil` is the session's to
/// mean: a walk not started, or one finished.
func hapticWalkState(for phase: TrailWalkPhase?) -> HapticWalkState {
    switch phase {
    case .none: .idle
    // No fix to wait for: a walk begins on a route the app already follows.
    case .following: .running
    case .paused: .paused
    }
}

/// Silent on every ending: see the file header.
func hapticFeedback(
    forWalkPhase old: TrailWalkPhase?,
    to new: TrailWalkPhase?
) -> HapticMoment? {
    guard new != nil else { return nil }
    return HapticMoment.walk(
        from: hapticWalkState(for: old),
        to: hapticWalkState(for: new)
    )
}

extension TrailWalkEnd {
    /// A walk too short to keep is a discard rather than a failure: the
    /// confirmation said so in advance.
    var hapticMoment: HapticMoment {
        switch self {
        case .kept: .walkSaved
        case .discarded: .walkDiscarded
        case .refused: .walkFailed
        }
    }
}

extension WalkHandOff {
    /// Felt as an End is. `nil` where the walk was already over.
    var hapticMoment: HapticMoment? {
        switch self {
        case let .ended(end, _): end.hapticMoment
        case .refused: .walkFailed
        case .noWalk, .overtaken: nil
        }
    }
}
