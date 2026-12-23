//
//  SceneLifecycleGate.swift
//  OpenHikes
//
//  Turns a stream of scene phases into the resign and active work that should
//  happen. iOS runs `active → inactive → background` on the way out and
//  `background → inactive → active` on the way back, and both `.inactive`
//  visits look identical. What tells them apart is whether `.background` has
//  been seen since the last `.active`.
//

import SwiftUI

nonisolated enum SceneLifecycleEvent: Equatable, Sendable {
    case becameActive
    /// A transition already accounted for by an earlier one.
    case redundant
    case willResignActive
}

nonisolated struct SceneLifecycleGate: Sendable {
    private var hasReachedBackground = false

    /// The work `phase` should cause, given everything seen before it.
    ///
    /// `.inactive` on the way out resigns, because it is the earliest moment
    /// the app knows it is losing the foreground. `.background` resigns too,
    /// because it is the last point before the app can be killed, and
    /// something may have changed in between.
    mutating func event(for phase: ScenePhase) -> SceneLifecycleEvent {
        switch phase {
        case .active:
            hasReachedBackground = false
            return .becameActive
        case .background:
            hasReachedBackground = true
            return .willResignActive
        default:
            // `.inactive` and anything a future SDK adds: a wrong guess costs
            // a redundant save here, and a hiker's recording the other way.
            return hasReachedBackground ? .redundant : .willResignActive
        }
    }
}
