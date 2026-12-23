//
//  BackgroundTimeReservation.swift
//  OpenHikes
//
//  The time iOS grants an app that asks before it suspends, which a download of
//  minutes needs once the phone is locked. The grant ends with the process, and
//  an app that has not ended its task when the grant expires is killed rather
//  than suspended. It needs no `UIBackgroundModes` entry.
//
//  A seam, because the app hosts both unit bundles, so a suite's real
//  reservation would be the whole process's, and because nothing makes the
//  system take a grant back on demand.
//

import Foundation
#if os(iOS)
import UIKit
#endif

/// A handle to background time the system granted. Opaque, so nothing above
/// this file imports UIKit to hold one.
nonisolated struct BackgroundTimeToken: Equatable, Sendable {
    let rawValue: Int
}

/// Where a long piece of work asks not to be suspended halfway through.
@MainActor
struct BackgroundTimeReservation {
    /// Asks for background time, and reports the handle to end it with, or
    /// `nil` when refused.
    ///
    /// - Parameter expirationHandler: run when the system is about to take the
    ///   time back. The caller has to stop and end the reservation from it.
    let begin: @MainActor (_ expirationHandler: @escaping @MainActor () -> Void)
        -> BackgroundTimeToken?
    let end: @MainActor (BackgroundTimeToken) -> Void

    /// The app's own, and the one place `beginBackgroundTask` is called.
    static let system = Self(
        begin: { expirationHandler in
            #if os(iOS)
            let identifier = UIApplication.shared.beginBackgroundTask(
                withName: "OfflineTileDownload",
                expirationHandler: { MainActor.assumeIsolated(expirationHandler) }
            )
            // A refusal, not a handle to end: ending what was never begun is a
            // crash.
            guard identifier != .invalid else { return nil }
            return BackgroundTimeToken(rawValue: identifier.rawValue)
            #else
            return nil
            #endif
        },
        end: { token in
            #if os(iOS)
            UIApplication.shared.endBackgroundTask(
                UIBackgroundTaskIdentifier(rawValue: token.rawValue)
            )
            #endif
        }
    )

    /// Always refused, for a launch that must not ask.
    static let unavailable = Self(
        begin: { _ in nil },
        end: { _ in /* nothing was begun */ }
    )

    /// What a downloader gets when its caller names none: the real reservation,
    /// except under a test launch, UI automation included.
    static var `default`: Self {
        AppLaunchEnvironment.isRunningTests ? .unavailable : .system
    }
}
