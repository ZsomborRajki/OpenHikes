//
//  HikeActivityContent.swift
//  OpenHikesShared
//
//  Turns the widget's two payloads, ``SharedRecordingSnapshot`` and
//  ``SharedTrailSnapshot``, into a Live Activity's attributes and content state,
//  so the Lock Screen never works out a figure of its own.
//

import Foundation

public extension HikeActivityAttributes {
    /// The fixed half of a recording's activity. It has no
    /// ``routeDistanceMeters``, because nothing knows how far the walk will be.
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

    /// The same, from the payload the widget is handed.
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
    /// - Parameter startedAt: what to order the activity by for a plain follow.
    ///   A walk under way carries its own start, which its clock counts from.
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

    /// Whether `other` is the same walk, which decides between updating a running
    /// activity and ending it to start another.
    ///
    /// The subject alone: a trail renamed or recolored mid-walk is still the same
    /// walk, and a restart would cost the hiker the panel's place on the Lock
    /// Screen.
    func describesSameWalk(as other: Self) -> Bool {
        subject == other.subject
    }
}

public extension HikeActivityAttributes.ContentState {
    /// A recording's live figures.
    ///
    /// - Parameter elapsedSeconds: the recorder's own elapsed time, which a
    ///   change of the date does not move, so that a clock corrected mid-hike
    ///   cannot make the Lock Screen's timer jump. The snapshot's two dates are
    ///   the fallback.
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
    /// A snapshot with no ``SharedTrailSnapshot/liveFix`` does not end the
    /// activity: the hiker has stepped off the trail or lost signal, and the
    /// trail's own numbers are shown with the position withheld. Without a walk
    /// the state is running with a clock at zero, which is never drawn.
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
    /// ActivityKit throttles an app that updates too often, and a change under
    /// the threshold is invisible at the width these numbers are drawn. The two
    /// heights are compared beside the distance, because a steep pitch gains
    /// fifty meters over ten of ground.
    ///
    /// ``offRouteMeters`` is compared only for being there. The panel reads it as
    /// a flag and draws the number nowhere; if it ever does, compare its size here
    /// too. The clock is no reason either, because it ticks by itself
    /// (``timerStart``).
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

    /// Whether a figure changed by enough to be worth redrawing. One that appears
    /// or goes always is: a chip comes or goes with it.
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

    /// The same figures, marked as a walk that has ended. Nothing is worked out
    /// again, or the panel and the saved hike could disagree.
    func finished() -> Self {
        var copy = self
        copy.runState = .finished
        return copy
    }
}

public extension HikeActivityAttributes.ContentState.RunState {
    /// The walk's own three states, as the activity's.
    init(walkState: SharedTrailSnapshot.Walk.State) {
        switch walkState {
        case .active: self = .running
        case .paused: self = .paused
        case .finished: self = .finished
        }
    }
}

public extension HikeActivityAttributes {
    /// How much of the followed trail is behind the hiker, or `nil` with no live
    /// fix or no route length. The widget's own arithmetic, ``RouteProgress``.
    func fractionComplete(for state: ContentState) -> Double? {
        guard state.offRouteMeters != nil, let routeDistanceMeters
        else { return nil }
        return RouteProgress.fraction(along: state.distanceMeters, of: routeDistanceMeters)
    }

    /// Distance left to the end of the followed trail, or `nil` on the same terms
    /// as ``fractionComplete(for:)``: to the end a walk is going for
    /// (``ContentState/metersLeft``), and otherwise to the trail's stored end.
    func remainingDistanceMeters(for state: ContentState) -> Double? {
        guard state.offRouteMeters != nil, let routeDistanceMeters
        else { return nil }
        return state.metersLeft
            ?? RouteProgress.remaining(along: state.distanceMeters, of: routeDistanceMeters)
    }

}
