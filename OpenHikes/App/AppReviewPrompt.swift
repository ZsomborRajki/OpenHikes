//
//  AppReviewPrompt.swift
//  OpenHikes
//
//  The App Store's rating prompt, asked for at two moments, by the owner's
//  decision: a recording saved from its Stop's name alert, and a walk that
//  finished the trail it followed.
//
//  Never from a button and never at launch, because Apple asks for it to
//  follow something a person has just finished. The system shows it at most
//  three times in a year, and never in a TestFlight build. That limit is the
//  only pacing, by the owner's decision.
//
//  Not for a recording that Siri, Control Center or the watch stopped, which
//  nobody named. Nor for a walk a recording takes over from, however much of
//  its trail it covered: the prompt would stand over the recording's start.
//
//  A moment with no scene in front asks nothing. Nor does a launch under test,
//  because a development build shows the prompt every time, over whatever a
//  test is about to tap.
//

import Foundation
import OpenHikesData
import os
import StoreKit
import UIKit

/// When the rating prompt may be asked for.
nonisolated enum AppReviewPolicy {
    /// What closed a kept walk, as far as the prompt is concerned.
    enum Ending: Equatable, Sendable {
        /// The hiker's *End and Save Hike* — see ``WalkEndQuestion``.
        case endAndSave
        /// Anything else: the trail's end, abandonment, an edit to its line,
        /// or a recording taking over from it.
        case other
    }

    /// Whether a kept walk finished the trail it followed: it reached the end,
    /// or *End and Save Hike* was tapped once it had covered
    /// ``TrailWalkPolicy/reachedEndFraction``.
    static func finishedTrail(_ reason: TrailWalkEndReason?, coveredFraction: Double, ending: Ending) -> Bool {
        switch reason {
        case .reachedEnd: true
        case .ended: ending == .endAndSave && coveredFraction >= TrailWalkPolicy.reachedEndFraction
        case .abandoned, .recorded, .routeChanged, nil: false
        }
    }
}

@MainActor
final class AppReviewPrompt {
    /// See ``LocationManager``'s deinit.
    nonisolated deinit { /* intentionally empty */ }

    /// What the prompt was asked for after, for the log.
    enum Moment {
        case recordingNamed
        case trailFinished
    }

    private static let logger = Logger(subsystem: "OpenHikes", category: "AppReview")

    /// Puts the prompt up over the scene in front, or answers `false` when
    /// no scene is in front. The seam a suite counts the prompts through.
    private let present: @MainActor () -> Bool

    init(present: @escaping @MainActor () -> Bool = AppReviewPrompt.presentInSceneInFront) {
        self.present = present
    }

    static func forThisLaunch() -> AppReviewPrompt? {
        AppLaunchEnvironment.isRunningTests ? nil : AppReviewPrompt()
    }

    func ask(after moment: Moment) {
        if !present() {
            Self.logger.info("No scene in front after \(String(describing: moment), privacy: .public); nothing asked")
        }
    }

    /// A walk the session kept, whatever closed it: asks when it reached
    /// its trail's end on its own — see ``TrailWalkSession/walkWasKept``.
    func walkWasKept(_ walk: HikeWalk) {
        askIfFinished(walk, ending: .other)
    }

    /// A walk *End and Save Hike* kept: asks when it covered its trail —
    /// see ``WalkEndQuestion/end()``.
    func walkWasEndedAndSaved(_ walk: HikeWalk) {
        askIfFinished(walk, ending: .endAndSave)
    }

    private func askIfFinished(_ walk: HikeWalk, ending: AppReviewPolicy.Ending) {
        let coveredFraction = walk.coveredFraction
        guard AppReviewPolicy.finishedTrail(walk.endReason, coveredFraction: coveredFraction, ending: ending) else {
            return
        }
        ask(after: .trailFinished)
    }

    static func presentInSceneInFront() -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return false }
        AppStore.requestReview(in: scene)
        return true
    }
}
