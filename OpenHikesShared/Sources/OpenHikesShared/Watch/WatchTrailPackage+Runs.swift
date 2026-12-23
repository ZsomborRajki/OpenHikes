//
//  WatchTrailPackage+Runs.swift
//  OpenHikesShared
//
//  Which of a trail's points are trail, and which legs between them are a
//  pause: a drive or a lift between two recorded pieces, or the jump between
//  two GPX `<trkseg>`s.
//
//  The watch's tracker and its map both read this, so the leg the map draws as
//  a pause is exactly the leg the tracker refuses. ``TrailRuns`` holds the
//  rule, because the trail widget and the phone's map break their lines by it
//  too.
//

public extension WatchTrailPackage {
    var runs: TrailRuns {
        TrailRuns(pointCount: points.count, pauseIndices: pauseIndices)
    }

    var pausedLegs: [Int] { runs.pausedLegs }

    /// The stretches that were walked.
    var walkedRuns: [Range<Int>] { runs.walkedRuns }

    /// The stretches nobody walked.
    var pausedStretches: [Range<Int>] { runs.pausedStretches }
}
