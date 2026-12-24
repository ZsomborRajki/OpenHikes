//
//  SystemHikeActivityPresenter.swift
//  OpenHikes
//
//  The ActivityKit half of ``HikeActivityPresenting``: calls into the
//  framework, and the handle it gives back. Whether to make one is
//  `HikeLiveActivityController`'s to decide, because no hosted test can run
//  anything here.
//

import ActivityKit
import Foundation
import OpenHikesShared
import os

@MainActor
final class SystemHikeActivityPresenter: HikeActivityPresenting {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "LiveActivity"
    )

    private var activity: Activity<HikeActivityAttributes>?
    /// The activities this process has ended. The framework's `end` can return
    /// while they still say `.active`. Read as live, a walk's closing figures
    /// would go in the sweep queued behind them, and a start would adopt a panel
    /// on its way out.
    private var endedIDs: Set<String> = []

    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func start(
        _ attributes: HikeActivityAttributes,
        state: HikeActivityAttributes.ContentState,
        staleAfter: TimeInterval
    ) async -> Bool {
        // Adopted, because an activity outlives the process that started it. A
        // second request would leave two on the Lock Screen, one of them frozen
        // and unowned.
        if let existing = Activity<HikeActivityAttributes>.activities.first(
            where: { candidate in
                candidate.attributes.describesSameWalk(as: attributes)
                    && isLive(candidate)
            }
        ) {
            activity = existing
            await update(state, staleAfter: staleAfter)
            return true
        }
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: Self.content(state, staleAfter: staleAfter),
                pushType: nil
            )
            return true
        } catch {
            // By the Settings switch, the system's per-app limit, or because the
            // request came from the background. Logged and reported, so that the
            // controller asks again; the recording itself is unaffected.
            Self.logger.notice(
                "Live Activity refused: \(error.localizedDescription, privacy: .public)"
            )
            activity = nil
            return false
        }
    }

    func update(
        _ state: HikeActivityAttributes.ContentState,
        staleAfter: TimeInterval
    ) async {
        guard let activity, isLive(activity) else { return }
        await Self.apply(
            Self.content(state, staleAfter: staleAfter),
            to: Handle(activity)
        )
    }

    func end(
        finalState: HikeActivityAttributes.ContentState?,
        dismissAfter: TimeInterval?
    ) async {
        guard let activity else { return }
        self.activity = nil
        endedIDs.insert(activity.id)
        let content = finalState.map { state in
            Self.content(state, staleAfter: nil)
        }
        let policy: ActivityUIDismissalPolicy = dismissAfter.map { delay in
            .after(.now.addingTimeInterval(delay))
        } ?? .immediate
        await Self.finish(Handle(activity), content: content, policy: policy)
    }

    /// Ends every live activity of `kind`, held or not. There can be two: a
    /// relaunch that starts one walk while another's panel is still up has both,
    /// since ``start(_:state:staleAfter:)`` adopts only the same walk.
    ///
    /// The held handle is dropped when it is one of them, because the framework
    /// accepts an `update` to an ended activity in silence.
    func endUnowned(_ kind: HikeActivityKind) async {
        let doomed = Activity<HikeActivityAttributes>.activities.filter { candidate in
            isLive(candidate) && kind.matches(candidate.attributes.subject)
        }
        guard !doomed.isEmpty else { return }
        if let activity, doomed.contains(where: { candidate in candidate.id == activity.id }) {
            self.activity = nil
        }
        endedIDs.formUnion(doomed.map(\.id))
        for candidate in doomed {
            await Self.finish(Handle(candidate), content: nil, policy: .immediate)
        }
    }

    /// Carries an `Activity` across an isolation boundary.
    ///
    /// ActivityKit does not declare `Activity` `Sendable`, so calling its
    /// `nonisolated` `async` methods from the main actor is a sending violation.
    /// It is a handle to a system service, and safe to call from anywhere. Used
    /// by the two functions below alone, so nothing else comes to rely on it.
    nonisolated private struct Handle: @unchecked Sendable {
        let activity: Activity<HikeActivityAttributes>

        init(_ activity: Activity<HikeActivityAttributes>) {
            self.activity = activity
        }
    }

    nonisolated private static func apply(
        _ content: ActivityContent<HikeActivityAttributes.ContentState>,
        to handle: Handle
    ) async {
        await handle.activity.update(content)
    }

    nonisolated private static func finish(
        _ handle: Handle,
        content: ActivityContent<HikeActivityAttributes.ContentState>?,
        policy: ActivityUIDismissalPolicy
    ) async {
        await handle.activity.end(content, dismissalPolicy: policy)
    }

    /// Wraps a state with the moment its figures stop being trustworthy. The
    /// system then marks the activity `.stale` and sets `context.isStale`, and
    /// dims nothing itself: showing it is for the views in `OpenWidget`.
    private static func content(
        _ state: HikeActivityAttributes.ContentState,
        staleAfter: TimeInterval?
    ) -> ActivityContent<HikeActivityAttributes.ContentState> {
        ActivityContent(
            state: state,
            staleDate: staleAfter.map { interval in
                state.updatedAt.addingTimeInterval(interval)
            }
        )
    }

    /// Whether the system still accepts updates for an activity. Handles to
    /// `.dismissed` and `.ended` ones linger, and updating one is a silent no-op.
    private func isLive(_ activity: Activity<HikeActivityAttributes>) -> Bool {
        guard !endedIDs.contains(activity.id) else { return false }
        return switch activity.activityState {
        // `.pending` is accepted and waiting to be shown. Read as dead, it would
        // have the app request a second one.
        case .pending, .active, .stale: true
        case .ended, .dismissed: false
        @unknown default: false
        }
    }
}
