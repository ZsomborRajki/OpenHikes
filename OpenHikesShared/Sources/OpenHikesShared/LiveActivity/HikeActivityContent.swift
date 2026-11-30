//
//  HikeActivityContent.swift
//  OpenHikesShared
//
//  Turns the two payloads the home screen widget already reads into a Live
//  Activity's attributes and content state.
//
//  These are the whole reason the activity shows "very similar data" to the
//  widget rather than merely similar-looking data: there is no second path
//  that computes an ascent or a percentage complete. Both surfaces are built
//  from ``SharedRecordingSnapshot`` and ``SharedTrailSnapshot``, so a change
//  to how a distance is derived reaches both or neither.
//

import Foundation

public extension HikeActivityAttributes {
    /// The fixed half of a recording's activity.
    ///
    /// A recording has no route and therefore no ``routeDistanceMeters``:
    /// nothing knows how far this walk is going to be, which is why its
    /// presentation leads with elapsed time and distance walked rather than
    /// with a percentage.
    static func recording(
        sessionID: UUID,
        title: String,
        tintHex: String,
        startedAt: Date
    ) -> Self {
        Self(
            subject: .recording(sessionID: sessionID),
            title: title,
            tintHex: tintHex,
            startedAt: startedAt
        )
    }

    /// The fixed half of a recording's activity, taken from the payload the
    /// widget is already being handed.
    static func recording(
        from snapshot: SharedRecordingSnapshot,
        title: String,
        tintHex: String
    ) -> Self {
        recording(
            sessionID: snapshot.sessionID,
            title: title,
            tintHex: tintHex,
            startedAt: snapshot.startedAt
        )
    }

    /// The fixed half of a followed trail's activity.
    ///
    /// - Parameter startedAt: what to order the activity by when the trail
    ///   is merely being followed. A walk under way carries its own start,
    ///   and that one wins: it is the instant the walk's clock counts from.
    static func following(
        from snapshot: SharedTrailSnapshot,
        startedAt: Date = .now
    ) -> Self {
        Self(
            subject: .following(hikeID: snapshot.hikeID),
            title: snapshot.title,
            tintHex: snapshot.tintHex,
            startedAt: snapshot.walk?.startedAt ?? startedAt,
            routeDistanceMeters: snapshot.totalDistanceMeters
        )
    }

    /// Whether `other` describes the same walk as this — which is what decides
    /// between updating a running activity and ending it to start another.
    ///
    /// Compares the subject alone. A trail renamed or re-tinted mid-walk is
    /// still the same walk, and ending a Live Activity to restart it would
    /// cost the hiker their place on the Lock Screen for a cosmetic change
    /// ActivityKit cannot deliver any other way.
    func describesSameWalk(as other: Self) -> Bool {
        subject == other.subject
    }
}

public extension HikeActivityAttributes.ContentState {
    /// A recording's live figures.
    ///
    /// - Parameter elapsedSeconds: the recorder's monotonic elapsed time.
    ///   Passed in rather than derived from the snapshot's dates because the
    ///   recorder measures from system uptime — so a clock correction mid-hike
    ///   cannot make the Lock Screen timer jump — and subtracting two wall
    ///   clock dates here would throw that away. Defaults to the wall clock
    ///   arithmetic for callers that have no better answer, which is the same
    ///   fallback `HikeRecorder.elapsedSeconds()` uses for a recovered session.
    init(
        recording snapshot: SharedRecordingSnapshot,
        elapsedSeconds: TimeInterval? = nil
    ) {
        self.init(
            distanceMeters: snapshot.distanceMeters,
            elevationGainMeters: snapshot.elevationGainMeters,
            averageSpeedMetersPerSecond: snapshot.averageSpeedMetersPerSecond,
            pointCount: snapshot.pointCount,
            runState: snapshot.isCapturingFixes ? .running : .paused,
            elapsedSeconds: elapsedSeconds ?? max(
                0,
                snapshot.updatedAt.timeIntervalSince(snapshot.startedAt)
            ),
            updatedAt: snapshot.updatedAt
        )
    }

    /// A followed trail's live figures.
    ///
    /// A snapshot with no ``SharedTrailSnapshot/liveFix`` is not an error and
    /// not a reason to end the activity — it is a hiker who has stepped off
    /// the trail or lost signal, and the right thing to show is the trail's
    /// own numbers with the position withheld. That is exactly what leaving
    /// `offRouteMeters` and `currentElevationMeters` `nil` says.
    ///
    /// A walk under way brings three more: its coverage, its run state and
    /// its clock. Without one the state reads as it always did — running,
    /// with a clock at zero that the presentation never draws.
    init(following snapshot: SharedTrailSnapshot) {
        self.init(
            distanceMeters: snapshot.liveFix?.distanceAlongRouteMeters ?? 0,
            elevationGainMeters: snapshot.elevationGainMeters,
            currentElevationMeters: snapshot.liveFix?.elevationMeters,
            offRouteMeters: snapshot.liveFix?.offRouteMeters,
            coveredFractionComplete: snapshot.walk?.coveredFraction,
            secondsLeft: snapshot.walk?.secondsLeft,
            metersLeft: snapshot.walk?.metersLeft,
            runState: snapshot.walk.map { walk in RunState(walkState: walk.state) } ?? .running,
            elapsedSeconds: snapshot.walk?.activeSeconds ?? 0,
            updatedAt: snapshot.updatedAt
        )
    }

    /// Whether this differs from `other` by enough to be worth an update.
    ///
    /// ActivityKit throttles an app that updates too often, and the budget is
    /// shared with everything else the app puts on the Lock Screen. A change
    /// under the threshold is invisible at the width these numbers are drawn
    /// at, so an update carrying only that is spent budget and nothing else —
    /// whereas pausing, resuming, or stepping off the trail changes what the
    /// activity *says* and must never be throttled away.
    ///
    /// **Every figure the panel draws is compared, not only the distance.**
    /// A recording up a steep pitch gains fifty metres against ten of
    /// ground: distance alone said nothing had happened while two of the
    /// three chips on screen were wrong. So the ascent chip and the current-
    /// elevation chip carry their own threshold, and a chip that appears or
    /// disappears is an update outright — that is the most visible change
    /// there is.
    ///
    /// **``offRouteMeters`` is compared for its nil-ness and deliberately not
    /// for its size.** It looks like an omission and is not: the panel reads
    /// it as a flag — `HikeActivityPresentation` asks only `!= nil`, for the
    /// *Off trail* status and for whether a percentage can be shown at all —
    /// and nothing anywhere draws the number. Spending an update on a hiker
    /// drifting from 100 m off-route to 800 m would redraw a panel that says
    /// exactly what it said before. It is also unreachable through today's
    /// publisher, which nils the whole fix rather than reporting a large
    /// deviation (`BackgroundTrailTracker.publishLiveFix`). If the panel ever
    /// starts drawing the figure, this is the line that has to change with it.
    ///
    /// The elapsed clock is deliberately not a reason: it ticks by itself
    /// through ``timerStart``.
    func warrantsUpdate(
        comparedTo other: Self,
        distanceThresholdMeters: Double = 25,
        elevationThresholdMeters: Double = 10
    ) -> Bool {
        if runState != other.runState { return true }
        if (offRouteMeters == nil) != (other.offRouteMeters == nil) { return true }
        if Self.differs(
            elevationGainMeters,
            from: other.elevationGainMeters,
            byAtLeast: elevationThresholdMeters
        ) { return true }
        if Self.differs(
            currentElevationMeters,
            from: other.currentElevationMeters,
            byAtLeast: elevationThresholdMeters
        ) { return true }
        return abs(distanceMeters - other.distanceMeters) >= distanceThresholdMeters
    }

    /// Whether an optional figure changed by enough to be worth redrawing.
    ///
    /// One of the two being absent is always worth it: that is a chip
    /// appearing or vanishing rather than a number moving.
    private static func differs(
        _ value: Double?,
        from other: Double?,
        byAtLeast threshold: Double
    ) -> Bool {
        switch (value, other) {
        case (nil, nil): false
        case let (value?, other?): abs(value - other) >= threshold
        default: true
        }
    }

    /// The same figures, marked as a walk that has ended.
    ///
    /// What a saved recording leaves on the Lock Screen for a few minutes
    /// afterwards: a stopped clock and a total. A marker rather than a
    /// recalculation — the caller that knows the walk is over also knows its
    /// final figures, and deriving them a second time here is how the panel
    /// and the saved hike would come to disagree.
    func finished() -> Self {
        var copy = self
        copy.runState = .finished
        return copy
    }
}

public extension HikeActivityAttributes.ContentState.RunState {
    /// The walk's own three words, as the activity says them.
    init(walkState: SharedTrailSnapshot.Walk.State) {
        switch walkState {
        case .active: self = .running
        case .paused: self = .paused
        case .finished: self = .finished
        }
    }
}

public extension HikeActivityAttributes {
    /// Fraction of the followed trail walked, or `nil` when there is no live
    /// fix or no route length to measure against.
    ///
    /// The same ``RouteProgress`` arithmetic ``SharedTrailSnapshot/fractionComplete``
    /// reads, so the Lock Screen and the widget draw one percentage.
    func fractionComplete(for state: ContentState) -> Double? {
        guard state.offRouteMeters != nil, let routeDistanceMeters
        else { return nil }
        return RouteProgress.fraction(along: state.distanceMeters, of: routeDistanceMeters)
    }

    /// Distance left to the end of the followed trail, or `nil` on the same
    /// terms as ``fractionComplete(for:)``: to the end a walk under way is
    /// going for — ``ContentState/metersLeft`` — and otherwise to the trail's
    /// stored end, as ``SharedTrailSnapshot/remainingDistanceMeters`` reads it.
    func remainingDistanceMeters(for state: ContentState) -> Double? {
        guard state.offRouteMeters != nil, let routeDistanceMeters
        else { return nil }
        return state.metersLeft
            ?? RouteProgress.remaining(along: state.distanceMeters, of: routeDistanceMeters)
    }

}
