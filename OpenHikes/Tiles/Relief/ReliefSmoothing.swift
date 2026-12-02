//
//  ReliefSmoothing.swift
//  OpenHikes
//
//  The two smoothings a tile's heights are given (``ReliefHeights``).
//
//  The first is a Gaussian a post or so wide, summed as it is: a few taps,
//  and exactly the weights asked for, because it is what turns the planes
//  between Copernicus' posts into a surface whose slope has no steps in it.
//  Each row is smoothed as far as it says for itself, along the row and
//  across the rows either side of it, so a row means the same heights in
//  every tile that samples it.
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
    /// `values`, `width` to a row, smoothed by a Gaussian: each row along
    /// itself by its own `across`, and then across the rows either side of
    /// it by its own `down`, both in samples. `sigmas` has one pair a row.
    static func smoothed(
        _ values: [Float],
        width: Int,
        sigmas: [(across: Double, down: Double)]
    ) -> [Float] {
        let height = values.count / width
        precondition(sigmas.count == height, "every row says how far it is smoothed")
        var rows = values
        values.withUnsafeBufferPointer { source in
            // Most tiles' rows are all in one band of latitude, and so are
            // all smoothed alike along themselves.
            var kernels: [Double: [Float]] = [:]
            for row in 0..<height {
                let sigma = sigmas[row].across
                let kernel = kernels[sigma] ?? kernel(sigma: sigma)
                kernels[sigma] = kernel
                let line = Line(start: row * width, step: 1, length: width)
                for column in 0..<width {
                    rows[row * width + column] = line.smoothed(at: column, of: source, by: kernel)
                }
            }
        }
        var smoothed = rows
        rows.withUnsafeBufferPointer { source in
            for row in 0..<height {
                let kernel = kernel(sigma: sigmas[row].down)
                for column in 0..<width {
                    let line = Line(start: column, step: width, length: height)
                    smoothed[row * width + column] = line.smoothed(at: row, of: source, by: kernel)
                }
            }
        }
        return smoothed
    }

    /// A Gaussian's weights, from its reach before the middle to its reach
    /// after; the one weight of a smoothing over nothing.
    private static func kernel(sigma: Double) -> [Float] {
        let reach = reach(sigma: sigma)
        guard reach > 0, sigma > 0 else { return [1] }
        return (-reach...reach).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
    }

    /// One row or one column of a grid: where its first sample is, and how
    /// far on the next.
    private struct Line {
        let start: Int
        let step: Int
        let length: Int

        /// The sample at `position` along the line as the mean of those
        /// around it, weighted by `kernel`: of the ones the line has and
        /// that have a height. `nan` stays `nan`.
        func smoothed(at position: Int, of source: UnsafeBufferPointer<Float>, by kernel: [Float]) -> Float {
            let own = source[start + position * step]
            guard !own.isNaN, kernel.count > 1 else { return own }
            let reach = kernel.count / 2
            var sum: Float = 0
            var weight: Float = 0
            for tap in max(position - reach, 0)...min(position + reach, length - 1) {
                let value = source[start + tap * step]
                guard !value.isNaN else { continue }
                let share = kernel[tap - position + reach]
                sum += value * share
                weight += share
            }
            return sum / weight
        }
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
