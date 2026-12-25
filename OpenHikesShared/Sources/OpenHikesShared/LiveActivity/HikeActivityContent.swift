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
        tintHex: String
    ) -> Self {
        Self(
            subject: .recording(sessionID: sessionID),
            title: title,
            tintHex: tintHex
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
            tintHex: tintHex
        )
    }

    /// The fixed half of a followed trail's activity.
    static func following(from snapshot: SharedTrailSnapshot) -> Self {
        Self(
            subject: .following(hikeID: snapshot.hikeID),
            title: snapshot.title,
            tintHex: snapshot.tintHex,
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
    /// A recording's live figures, with the clock the widget reads
    /// (``SharedRecordingSnapshot/recordedSeconds``).
    init(recording snapshot: SharedRecordingSnapshot) {
        self.init(
            distanceMeters: snapshot.distanceMeters,
            elevationGainMeters: snapshot.elevationGainMeters,
            averageSpeedMetersPerSecond: snapshot.averageSpeedMetersPerSecond,
            pointCount: snapshot.pointCount,
            runState: snapshot.isCapturingFixes ? .running : .paused,
            elapsedSeconds: snapshot.recordedSeconds,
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

    private static let distanceThresholdMeters: Double = 25
    private static let elevationThresholdMeters: Double = 10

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
    func warrantsUpdate(comparedTo other: Self) -> Bool {
        if runState != other.runState { return true }
        if (offRouteMeters == nil) != (other.offRouteMeters == nil) { return true }
        if Self.differs(
            elevationGainMeters,
            from: other.elevationGainMeters,
            byAtLeast: Self.elevationThresholdMeters
        ) { return true }
        if Self.differs(
            currentElevationMeters,
            from: other.currentElevationMeters,
            byAtLeast: Self.elevationThresholdMeters
        ) { return true }
        return abs(distanceMeters - other.distanceMeters) >= Self.distanceThresholdMeters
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
