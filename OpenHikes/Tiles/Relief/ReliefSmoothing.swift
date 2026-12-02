//
//  ReliefSmoothing.swift
//  OpenHikes
//
//  The two smoothings a tile's heights are given (``ReliefHeights``).
//
//  The first is a Gaussian a post or so wide, summed as it is: a few taps,
//  and exactly the weights asked for, because it is what turns the planes
//  between Copernicus' posts into a surface whose slope has no steps in it.
//
//  The second leaves only the ranges, and is seven samples wide, which
//  summed the same way would be most of the work of drawing a tile. So it is
//  three passes of a running mean each way, which come to nearly the same
//  bell, in the time of three sums whatever its width. Its reach is exact,
//  three times the mean's own (``broadReach``), which is what lets a tile's
//  margin hold all of it.
//
//  A height that is `nan` stays so, and is left out of its neighbors' sums.
//

import Foundation

nonisolated enum ReliefSmoothing {
    /// `values`, `width` to a row, smoothed by a Gaussian of `across`
    /// samples along the rows and `down` along the columns.
    static func smoothed(_ values: [Float], width: Int, across: Double, down: Double) -> [Float] {
        let rows = Lines(count: values.count / width, length: width, step: 1, lineStep: width)
        let columns = Lines(count: width, length: values.count / width, step: width, lineStep: 1)
        return gaussian(gaussian(values, along: rows, sigma: across), along: columns, sigma: down)
    }

    /// How many samples either side a Gaussian of `sigma` is summed over.
    static func reach(sigma: Double) -> Int {
        Int((sigma * reachInSigmas).rounded(.up))
    }

    /// How many standard deviations of a Gaussian are summed either side.
    private static let reachInSigmas = 2.5

    /// `values`, `width` to a row, smoothed until only what is tens of
    /// samples across is left: about a Gaussian of seven and a half.
    static func broad(_ values: [Float], width: Int) -> [Float] {
        let rows = Lines(count: values.count / width, length: width, step: 1, lineStep: width)
        let columns = Lines(count: width, length: values.count / width, step: width, lineStep: 1)
        var smoothed = values
        for _ in 0..<broadPasses {
            smoothed = mean(mean(smoothed, along: rows, radius: broadRadius), along: columns, radius: broadRadius)
        }
        return smoothed
    }

    /// The running mean's reach either side, and how many times it is run.
    private static let broadRadius = 7
    private static let broadPasses = 3
    /// How far from a sample ``broad(_:width:)`` reads.
    static let broadReach = broadRadius * broadPasses

    /// The lines of a grid a pass runs along: its rows, or its columns.
    private struct Lines {
        let count: Int
        let length: Int
        /// From one sample of a line to the next, and from one line's first
        /// to the next line's.
        let step: Int
        let lineStep: Int
    }

    private static func gaussian(_ values: [Float], along lines: Lines, sigma: Double) -> [Float] {
        let reach = reach(sigma: sigma)
        guard reach > 0, sigma > 0 else { return values }
        let kernel = (-reach...reach).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        var result = values
        values.withUnsafeBufferPointer { source in
            for line in 0..<lines.count {
                let start = line * lines.lineStep
                for index in 0..<lines.length where !source[start + index * lines.step].isNaN {
                    var sum: Float = 0
                    var weight: Float = 0
                    for tap in max(index - reach, 0)...min(index + reach, lines.length - 1) {
                        let value = source[start + tap * lines.step]
                        guard !value.isNaN else { continue }
                        let share = kernel[tap - index + reach]
                        sum += value * share
                        weight += share
                    }
                    result[start + index * lines.step] = sum / weight
                }
            }
        }
        return result
    }

    /// Each sample as the mean of those within `radius` of it along its
    /// line, the ones the line has: a running sum, in `Double`, because a
    /// sum of heights carried along three hundred samples in `Float` drifts
    /// by more than the slope it is read for.
    private static func mean(_ values: [Float], along lines: Lines, radius: Int) -> [Float] {
        var result = values
        values.withUnsafeBufferPointer { source in
            for line in 0..<lines.count {
                let start = line * lines.lineStep
                var sum = 0.0
                var count = 0.0
                let add = { (index: Int, sign: Double) in
                    let value = source[start + index * lines.step]
                    guard !value.isNaN else { return }
                    sum += Double(value) * sign
                    count += sign
                }
                for index in 0...min(radius, lines.length - 1) {
                    add(index, 1)
                }
                for index in 0..<lines.length {
                    if count > 0, !source[start + index * lines.step].isNaN {
                        result[start + index * lines.step] = Float(sum / count)
                    }
                    if index + radius + 1 < lines.length { add(index + radius + 1, 1) }
                    if index - radius >= 0 { add(index - radius, -1) }
                }
            }
        }
        return result
    }
}
