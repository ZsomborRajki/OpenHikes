//
//  AppReviewPrompt.swift
//  OpenHikes
//
//  The App Store's rating prompt, asked for when a hike has just come to
//  something, by the owner's decision: a recording saved under the name its
//  Stop asked for, and a walk that finished the trail it followed — an
//  imported GPX file's, a drawn trail's, or any other line in the library.
//  A walk finished it when it reached the end on its own, or when *End and
//  Save Hike* was tapped once it had covered as much — see
//  ``AppReviewPolicy/finishedTrail(_:coveredFraction:ending:)``.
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
//  partway, abandoned, or ended by an edit to its line. Nor one a recording
//  takes over from, *Record Instead* or *End Hike and Record*, however much
//  of its trail it covered: the prompt would stand over the recording's
//  start, and the hiker is setting off, not finishing.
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
    /// What closed a kept walk, as far as the prompt is concerned.
    enum Ending: Equatable, Sendable {
        /// The hiker's *End and Save Hike* — see ``WalkEndQuestion``.
        case endAndSave
        /// Anything else: the trail's end, abandonment, an edit to its line,
        /// or a recording taking over from it.
        case other
    }

    /// Whether a kept walk finished the trail it followed: it reached the
    /// end, or *End and Save Hike* was tapped once it covered as much as a
    /// walk that reaches the end has to — see
    /// ``TrailWalkPolicy/reachedEndFraction``. A walk a recording took over
    /// from is ended too, but by ``Ending/other``, and is no finish.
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

    /// Asks StoreKit for the prompt over the scene in front.
    static func presentInSceneInFront() -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return false }
        AppStore.requestReview(in: scene)
        return true
    }
}
