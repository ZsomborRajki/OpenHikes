//
//  AppReviewPrompt.swift
//  OpenHikes
//
//  The App Store's rating prompt, asked for when a hike has just come to
//  something, by the owner's decision: a recording saved under the name its
//  Stop asked for, and a walk that finished the trail it followed — an
//  imported GPX file's, a drawn trail's, or any other line in the library.
//
//  Never from a button and never at launch. Apple asks for the prompt to
//  follow something a person has just finished, and the prompt is the
//  system's to show: it may show nothing, shows it at most three times in a
//  year, never in a TestFlight build, and every time in a development build.
//  That limit is the only pacing, by the owner's decision: the app keeps no
//  count of its own.
//
//  A recording stopped by Siri, Control Center or the watch is named by the
//  app and never asked, so it is not one of the moments: the name alert's
//  Save is — see ``RecordingStopQuestion/save()``. Nor is a walk left
//  partway, abandoned, or ended by an edit to its line — see
//  ``AppReviewPolicy/finishedTrail(_:coveredFraction:)``.
//
//  A moment with no scene in front, such as a walk that reached its end with
//  the phone in a pocket, asks nothing.
//
//  No suite and no UI launch asks: a development build would put the prompt
//  over whatever a test is about to tap.
//

import Foundation
import OpenHikesData
import os
import StoreKit
import UIKit

/// When the rating prompt may be asked for.
nonisolated enum AppReviewPolicy {
    /// Whether a kept walk finished the trail it followed: it reached the
    /// end, or End was tapped once it covered as much as a walk that reaches
    /// the end has to — see ``TrailWalkPolicy/reachedEndFraction``.
    static func finishedTrail(_ reason: TrailWalkEndReason?, coveredFraction: Double) -> Bool {
        switch reason {
        case .reachedEnd: true
        case .ended: coveredFraction >= TrailWalkPolicy.reachedEndFraction
        case .abandoned, .recorded, .routeChanged, nil: false
        }
    }
}

@MainActor
final class AppReviewPrompt {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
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

    /// The prompt for this launch, or `nil` for one under test.
    static func forThisLaunch() -> AppReviewPrompt? {
        AppLaunchEnvironment.isRunningTests ? nil : AppReviewPrompt()
    }

    /// Asks the system for the prompt after `moment`.
    func ask(after moment: Moment) {
        if !present() {
            Self.logger.info("No scene in front after \(String(describing: moment), privacy: .public); nothing asked")
        }
    }

    /// A walk was kept: asks when it finished its trail.
    func walkWasKept(_ walk: HikeWalk) {
        guard AppReviewPolicy.finishedTrail(walk.endReason, coveredFraction: walk.coveredFraction) else { return }
        ask(after: .trailFinished)
    }

    /// Asks StoreKit for the prompt over the scene in front.
    static func presentInSceneInFront() -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return false }
        AppStore.requestReview(in: scene)
        return true
    }
}
