//
//  TrailDraftSettleSupport.swift
//  OpenHikesTests
//
//  Lets the trail maker's drawing settle on a clock a suite holds.
//
//  ``TrailDraftElevation`` asks about the line once it has stood still for
//  its quiet period, measured on the clock it was handed. A suite hands it a
//  ``CommunitySearchClock`` and moves that on by the quiet period each time
//  the debounce is waiting on it, until the effect the suite is after holds.
//
//  More than once only when the debounce lets a change through before it has
//  read the one that replaced it, which it can: it reads the changes on a
//  task of its own, and nothing a suite can wait on says it has caught up.
//  The elevation drops a change that is no longer the newest, and the newer
//  one then waits out a quiet period of its own.
//

@testable import OpenHikes
import Testing

/// How many quiet periods one settle may move the clock through before it
/// stops and reports what it was waiting for.
///
/// One is the ordinary case, and a second follows a change the debounce let
/// through late (see the file header). More than that is a drawing that never
/// settles, which a budget should fail rather than outlast.
private let quietPeriodBudget = 4

/// Moves `clock` on by ``TrailDraftElevation/quietPeriod`` whenever the
/// debounce is waiting on it, until `condition` holds.
///
/// - Parameters:
///   - description: Named in the failure if the condition never holds.
///   - condition: The effect being waited for, evaluated on the main actor.
@MainActor
func settleTrailDraft(
    on clock: CommunitySearchClock,
    until description: Comment,
    sourceLocation: SourceLocation = #_sourceLocation,
    condition: @escaping @MainActor () -> Bool
) async {
    for _ in 0..<quietPeriodBudget {
        await settleDelegateHop(until: description, sourceLocation: sourceLocation) {
            condition() || clock.pendingWaits > 0
        }
        if condition() { return }
        // Neither, so the hop ran out of time and has already said what for.
        guard clock.pendingWaits > 0 else { return }
        clock.advance(by: TrailDraftElevation.quietPeriod)
    }
    await settleDelegateHop(until: description, sourceLocation: sourceLocation, condition: condition)
}
