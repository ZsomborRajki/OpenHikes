//
//  HikeActivityPresenting.swift
//  OpenHikes
//
//  The seam between the app's Live Activity policy and ActivityKit, which
//  refuses outright under `xcodebuild test` (*Settled decisions* in AGENTS.md).
//  When to start, update and end is `HikeLiveActivityController`'s, above it.
//

import Foundation
import OpenHikesShared

/// Which walks a takedown applies to.
///
/// Coarser than ``HikeActivityAttributes/Subject``, because the paths that need
/// it cannot name the walk: when a recording's journal is missing, so is its
/// session's identifier, and all the app knows is that no recording may be on
/// the Lock Screen.
enum HikeActivityKind: CaseIterable, Equatable {
    case following
    case recording

    func matches(_ subject: HikeActivityAttributes.Subject?) -> Bool {
        guard let subject else { return false }
        switch self {
        case .following: return !subject.isRecording
        case .recording: return subject.isRecording
        }
    }
}

/// What the controller needs from ActivityKit, and nothing more.
@MainActor
protocol HikeActivityPresenting: AnyObject {
    /// The per-app Live Activities switch in Settings, which the app only reads.
    var areActivitiesEnabled: Bool { get }

    /// What the *system* is showing for this app, or `nil` for nothing.
    ///
    /// The system's answer and never the held handle's, because a panel outlives
    /// the process that started it. ``HikeLiveActivityController/activeSubject``
    /// is what this process is presenting, and the two differ after a relaunch.
    var activeSubject: HikeActivityAttributes.Subject? { get }

    /// Requests a new activity, or adopts the one already running for the same
    /// walk, and answers whether one is running for it now.
    ///
    /// A refusal is reported to the controller, which would otherwise send the
    /// walk's later figures to an `update` with nothing to address. The hiker is
    /// told nothing, because there is nothing to do about it mid-hike.
    /// ActivityKit refuses a request made in the background
    /// (`ActivityAuthorizationError.visibility`), where an intent run on a locked
    /// phone starts a recording.
    func start(
        _ attributes: HikeActivityAttributes,
        state: HikeActivityAttributes.ContentState,
        staleAfter: TimeInterval
    ) async -> Bool

    func update(
        _ state: HikeActivityAttributes.ContentState,
        staleAfter: TimeInterval
    ) async

    /// Ends the activity this process holds, showing `finalState`.
    ///
    /// - Parameter dismissAfter: how long the finished activity stays on the
    ///   Lock Screen. `nil` removes it at once.
    func end(
        finalState: HikeActivityAttributes.ContentState?,
        dismissAfter: TimeInterval?
    ) async

    /// Ends every activity of `kind` the system is showing for this app,
    /// including ones this process never started, which
    /// `end(finalState:dismissAfter:)` has no handle to reach.
    ///
    /// It leaves no final state, because this process cannot describe the walk
    /// the figures belong to.
    func endUnowned(_ kind: HikeActivityKind) async
}
