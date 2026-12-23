//
//  HapticWalkState.swift
//  OpenHikesShared
//
//  The one table that says what a walk changing state feels like, shared by
//  `HikeRecorder.Phase` and `WatchRecorder.Phase`, which cannot see each
//  other. Each projects into ``HapticWalkState`` beside its own declaration.
//
//  The table is driven by the transition, not the destination: on iOS a saved
//  walk and a discarded one both end at `.idle`, and only a save gets there
//  through `.saving`.
//

/// A walk's state, in the only terms the haptic table needs. Nothing here
/// drives what is on screen.
public enum HapticWalkState: String, CaseIterable, Equatable, Sendable {
    /// Could not be started, continued or kept.
    case failed = "failed"
    /// Written down, and the result is on screen. The watch ends here; iOS
    /// returns to ``idle`` instead and is told apart by ``saving``.
    case finished = "finished"
    /// No walk under way.
    case idle = "idle"
    /// Not drawing a line, and not over.
    case paused = "paused"
    /// Asked for, and not yet drawing a line — waiting on a fix, on Health, or
    /// on the hiker answering a permission prompt.
    case preparing = "preparing"
    /// A walk from a previous launch is being pieced back together. Silent in
    /// both directions, because the hiker did not ask for it.
    case recovering = "recovering"
    /// Drawing a line.
    case running = "running"
    /// Over, and being written down.
    case saving = "saving"
}

public extension HapticMoment {
    /// What a walk moving from `old` to `new` feels like, or nothing, which is
    /// the common answer.
    static func walk(
        from old: HapticWalkState,
        to new: HapticWalkState
    ) -> HapticMoment? {
        // The projections into this type are lossy, so two different phases
        // can arrive as one state, which is a redraw rather than news.
        guard old != new else { return nil }
        switch (old, new) {
        // Answered first, so that a failure out of a recovery, which is
        // otherwise silent, is reported too.
        case (_, .failed):
            return .walkFailed

        // Nothing else about a recovery was asked for, so nothing is said.
        case (.recovering, _), (_, .recovering):
            return nil

        // `.running` as well as `.preparing`, because a walk along a trail
        // (``TrailWalkSession``) has no fix to wait for.
        case (.idle, .preparing), (.idle, .running):
            return .walkBegan
        case (.failed, .preparing), (.failed, .running):
            return .walkBegan

        // The first accepted fix.
        case (.preparing, .running):
            return .trackingBegan

        case (.running, .paused):
            return .walkPaused
        case (.paused, .running):
            return .walkResumed

        // The watch stops on a screen showing the walk, and iOS goes back to
        // an idle recorder.
        case (_, .finished), (.saving, .idle):
            return .walkSaved

        // Thrown away: everything reaching `.idle` without passing through
        // `.saving`.
        case (.running, .idle), (.paused, .idle):
            return .walkDiscarded

        // Acknowledging a result, and every internal step of a save: the hiker
        // has already been told.
        default:
            return nil
        }
    }
}
