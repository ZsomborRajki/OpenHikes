//
//  LineThinning.swift
//  OpenHikes
//
//  Ramer–Douglas–Peucker, for every line thinned to a tolerance: a row's, a
//  shared route's outline and a stroke drawn in the trail maker. The library's
//  outline on the map is cut to a number of points instead, by an algorithm of
//  its own (`LibraryLineOutline`).
//

nonisolated enum LineThinning {
    /// `points` without those that stand within `tolerance` of the line that
    /// replaces them, both ends kept.
    ///
    /// The spans wait on an explicit stack rather than in recursion: the worst
    /// case is one point per level, and a recorded day is tens of thousands of
    /// points.
    ///
    /// - Parameter distance: How far a point, given first, stands from the
    ///   line between the two after it. Measured to the segment, never to the
    ///   infinite line through it: a walk there and back turns round on the
    ///   line through its two ends, and a loop's two ends are one point with
    ///   no line through it at all.
    static func thinned<Point>(
        _ points: [Point],
        tolerance: Double,
        distance: (_ point: Point, _ start: Point, _ end: Point) -> Double
    ) -> [Point] {
        guard points.count > 2 else { return points }
        var isKept = [Bool](repeating: false, count: points.count)
        isKept[0] = true
        isKept[points.count - 1] = true
        var spans = [(first: 0, last: points.count - 1)]
        while let span = spans.popLast() {
            guard span.last > span.first + 1 else { continue }
            var farthest = span.first
            var largest = 0.0
            for index in (span.first + 1)..<span.last {
                let measured = distance(points[index], points[span.first], points[span.last])
                if measured > largest {
                    largest = measured
                    farthest = index
                }
            }
            guard largest > tolerance else { continue }
            isKept[farthest] = true
            spans.append((first: span.first, last: farthest))
            spans.append((first: farthest, last: span.last))
        }
        return zip(points, isKept).compactMap { point, kept in kept ? point : nil }
    }
}
