//
//  WalkShareElevationShape.swift
//  OpenHikes
//
//  The trail's heights as a drawing for the share card: the profile fitted
//  into a unit box once, with the stretches the walk covered marked along it,
//  as ``WalkShareRouteShape`` is the trail's line fitted into a unit square.
//
//  Drawn from the profile's plotted samples, which are already thinned to
//  what a chart resolves and always keep the true high and low points (see
//  ``RouteProfile/samples``), so the box's top and bottom are the trail's.
//

import CoreGraphics
import Foundation
import OpenHikesData

nonisolated struct WalkShareElevationShape: Equatable, Sendable {
    /// The profile in a unit box: x the share of the trail's length, y 0 at
    /// the highest point and 1 at the lowest, as a screen counts. One line
    /// per walked run, each of two points or more; nothing across a pause.
    let profile: [[CGPoint]]
    /// The covered stretches, as shares of the trail's length.
    let walked: [ClosedRange<CGFloat>]

    static let empty = Self(profile: [], walked: [])

    /// Nothing to draw: a trail with no heights, or with one.
    var isEmpty: Bool { profile.isEmpty }

    /// A climb smaller than this is drawn as level ground rather than
    /// stretched to the box's height, where a metre of GPS noise would read
    /// as a mountain.
    static let minimumReliefMeters = 10.0

    init(profile: [[CGPoint]], walked: [ClosedRange<CGFloat>]) {
        self.profile = profile
        self.walked = walked
    }

    /// - Parameters:
    ///   - samples: the trail's plotted heights, in order.
    ///   - lengthMeters: the trail's walked length, which the samples'
    ///     distances are along.
    ///   - walked: the covered stretches, in metres along the same trail, or
    ///     none for a trail that is no longer the one the walk was along.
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
                x: min(max(sample.distanceMeters / lengthMeters, 0), 1),
                y: min(max(0.5 - (sample.elevation - middle) / relief, 0), 1)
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
                let lower = min(max(range.lowerBound / lengthMeters, 0), 1)
                let upper = min(max(range.upperBound / lengthMeters, 0), 1)
                return upper > lower ? CGFloat(lower)...CGFloat(upper) : nil
            }
        )
    }
}
