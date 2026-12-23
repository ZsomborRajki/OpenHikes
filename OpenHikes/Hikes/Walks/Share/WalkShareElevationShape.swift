//
//  WalkShareElevationShape.swift
//  OpenHikes
//
//  The trail's heights as a drawing for the share card: the profile fitted
//  into a unit box once, with the covered stretches marked along it. Drawn
//  from the plotted samples, which always keep the true high and low points
//  (``RouteProfile/samples``).
//

import CoreGraphics
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct WalkShareElevationShape: Equatable, Sendable {
    /// In a unit box: x the share of the trail's length, y 0 at the highest
    /// point and 1 at the lowest. One line per walked run, each of two points
    /// or more; nothing across a pause.
    let profile: [[CGPoint]]
    /// As shares of the trail's length.
    let walked: [ClosedRange<CGFloat>]

    static let empty = Self(profile: [], walked: [])

    var isEmpty: Bool { profile.isEmpty }

    /// A climb smaller than this is not stretched to the box's height, where a
    /// meter of GPS noise would read as a mountain.
    static let minimumReliefMeters = 10.0

    init(profile: [[CGPoint]], walked: [ClosedRange<CGFloat>]) {
        self.profile = profile
        self.walked = walked
    }

    /// - Parameters:
    ///   - lengthMeters: the trail's walked length, which the samples'
    ///     distances are along.
    ///   - walked: in meters along the same trail, or none for a trail changed
    ///     since the walk.
    init(samples: [ElevationSample], lengthMeters: Double, walked: [ClosedRange<Double>]) {
        guard samples.count > 1, lengthMeters > 0,
              let low = samples.map(\.elevation).min(),
              let high = samples.map(\.elevation).max()
        else {
            self = .empty
            return
        }
        // Level ground sits on the box's middle line; anything else spans it.
        let relief = max(high - low, Self.minimumReliefMeters)
        let middle = (high + low) / 2

        func fit(_ sample: ElevationSample) -> CGPoint {
            CGPoint(
                x: (sample.distanceMeters / lengthMeters).clamped(to: 0...1),
                y: (0.5 - (sample.elevation - middle) / relief).clamped(to: 0...1)
            )
        }

        var lines: [[CGPoint]] = []
        var open: [CGPoint] = []
        for sample in samples {
            if sample.resumesAfterPause, !open.isEmpty {
                lines.append(open)
                open = []
            }
            open.append(fit(sample))
        }
        lines.append(open)

        self.init(
            profile: lines.filter { $0.count > 1 },
            walked: walked.compactMap { range in
                let lower = (range.lowerBound / lengthMeters).clamped(to: 0...1)
                let upper = (range.upperBound / lengthMeters).clamped(to: 0...1)
                return upper > lower ? CGFloat(lower)...CGFloat(upper) : nil
            }
        )
    }
}
