//
//  ElevationAccumulator.swift
//  OpenHikesShared
//
//  The one definition of "climbed", shared by the phone and the watch.
//

import Foundation

/// Running elevation totals over a sequence of points: the extremes, and the
/// climb and descent between them, counted in runs so that sensor noise is not
/// read as terrain.
///
/// The deadband lives here and not at a call site, because a recorded hike and
/// an imported one have to give comparable numbers.
public struct ElevationAccumulator: Sendable, Equatable {
    /// How far elevation has to reverse before the climb it interrupted is
    /// counted.
    ///
    /// Without it noise adds up in one direction forever: 2,000 points
    /// wandering ±1.5 m around one height come to about 965 m of climb, and the
    /// longer the hike the more wrong the number.
    ///
    /// Three meters is above the barometer's short-term noise and below
    /// anything a hiker would call a rise. Raw GPS height wanders by 5 to 15 m,
    /// which it cannot clean, but it bounds the damage to the size of the noise
    /// instead of the size times the point count.
    public static let reversalThresholdMeters = 3.0

    public private(set) var count = 0
    public private(set) var minimumMeters: Double?
    public private(set) var maximumMeters: Double?

    /// A parameter only for the tests; every caller takes the default.
    public let reversalThresholdMeters: Double

    private var committedGain = 0.0
    private var committedLoss = 0.0

    /// The elevation the current run started from, and the furthest it has
    /// reached. What is between them counts at once, and is committed when the
    /// direction reverses far enough.
    private var anchor: Double?
    private var extreme: Double?

    public init(reversalThresholdMeters: Double = Self.reversalThresholdMeters) {
        self.reversalThresholdMeters = reversalThresholdMeters
    }

    /// Feeds one point's elevation in. A point without one is skipped, and the
    /// next height is compared with the last there was. So is one that is not
    /// finite: NaN loses every comparison, and `min` and `max` would lose the
    /// whole route's extremes to it.
    public mutating func record(_ elevation: Double?) {
        guard let elevation, elevation.isFinite else { return }
        count += 1
        minimumMeters = min(minimumMeters ?? elevation, elevation)
        maximumMeters = max(maximumMeters ?? elevation, elevation)

        guard let runStart = anchor, let runPeak = extreme else {
            anchor = elevation
            extreme = elevation
            return
        }

        if runPeak >= runStart {
            // Short of the threshold below the high is noise on the way up.
            if elevation > runPeak {
                extreme = elevation
            } else if runPeak - elevation >= reversalThresholdMeters {
                committedGain += runPeak - runStart
                anchor = runPeak
                extreme = elevation
            }
        } else {
            if elevation < runPeak {
                extreme = elevation
            } else if elevation - runPeak >= reversalThresholdMeters {
                committedLoss += runStart - runPeak
                anchor = runPeak
                extreme = elevation
            }
        }
    }

    /// Closes the run in progress, for a gap whose rise nobody walked, such as
    /// a pause.
    public mutating func endRun() {
        committedGain = gainMeters
        committedLoss = lossMeters
        anchor = nil
        extreme = nil
    }

    /// Meters climbed, the run in progress included: a recording reads this
    /// live, and no caller has to finish the accumulator.
    public var gainMeters: Double {
        guard let anchor, let extreme, extreme > anchor else { return committedGain }
        return committedGain + (extreme - anchor)
    }

    public var lossMeters: Double {
        guard let anchor, let extreme, extreme < anchor else { return committedLoss }
        return committedLoss + (anchor - extreme)
    }

    /// Whether gain and loss mean anything yet: a single height is a position,
    /// not a change.
    public var hasChange: Bool { count > 1 }
}
