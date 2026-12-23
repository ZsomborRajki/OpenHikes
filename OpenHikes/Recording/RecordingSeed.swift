//
//  RecordingSeed.swift
//  OpenHikes
//
//  What a recording begins with when it takes over from a hike already under
//  way: the ground already covered. ``RecordingSeed/carrying(_:along:)`` makes
//  one of a walk along a trail.
//
//  The points go into the journal in the one call that starts the session, so
//  a crash a moment later recovers a recording that has them. The live state
//  is then rebuilt from them, as recovery does.
//
//  The walk was ended before the recording was asked for, so a start that
//  fails before a session takes the seed would leave the ground nowhere. The
//  recorder keeps it as ``HikeRecorder/unclaimedSeed``, for the recording
//  screen's Start to try the handoff again.
//
//  Kept only until something happens that a recording clocked from its start
//  would take in: any other start asked for, a session that starts, a walk
//  that starts, or the recording screen opened from a library row. Nothing
//  keeps it past this launch.

import Foundation
import OpenHikesShared

/// The points a recording begins with, and when the hike they belong to began.
nonisolated struct RecordingSeed: Equatable, Sendable {
    /// When the hike began, which the recording takes as its own start.
    let startedAt: Date
    /// The ground already covered, oldest first and each later than the one
    /// before. A point the hike did not reach from the one before it carries
    /// ``RecordingPointFlags/resumed``.
    let points: [RecordingPoint]
}

extension HikeRecorder {
    /// Lets go of ``unclaimedSeed``: a walk has started, or the recording
    /// screen is up for something else.
    func letGoOfUnclaimedWalk() {
        unclaimedSeed = nil
    }

    /// Takes the session just made on from the points it was started with,
    /// which are already in its journal: what
    /// ``recoverOpenSession(automaticallyResume:)`` does with the points it
    /// reads back.
    func adoptCarriedSeed(_ seed: RecordingSeed?) {
        guard let seed, let last = seed.points.last else { return }
        carriedSeed = nil
        lastAcceptedPoint = last
        // A fix taken before the last carried point is the hike's own past.
        // One taken since is news, however long ago the recording was asked
        // for.
        fixWindow = RecordingFixWindow(opensAt: last.timestamp)
        // The recording's clock counts from when the hike began.
        sessionUptimeBase = uptime() - max(0, clock().timeIntervalSince(seed.startedAt))
        rebuildLiveState(from: seed.points)
        // The heights carried are the trail's own and the next fix's the
        // receiver's, whose difference is no climb. So the barometer measures
        // on from where the carried line ends, with GPS let in slowly.
        elevationFilter.restart(at: last.elevation)
        // Where the hike started, not where the recording took over.
        nameStartPlace(at: seed.points.first?.coordinate)
        if phase != .recording {
            phase = .recording
        }
        publishSharedRecordingSnapshot(force: true)
    }
}
