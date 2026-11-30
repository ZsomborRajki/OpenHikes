//
//  SquareStepClip.swift
//  OpenHikes
//
//  Whether a straight step passes through a box, edges included. Two readers
//  of the squares stand in for Overpass's box with it, which finds a way by
//  any segment that crosses the box and not only by a node inside: the day
//  hikes a search offers (`CellArea` in `CuratedTrailDecoding+Cells.swift`)
//  and the ways that belong to a region of the trail graph
//  (``TrailGraphSquareLibrary/crosses(from:to:_:)``). So the test is written
//  once, and a fix to it reaches both.
//
//  It works on the plane, in whatever units the caller's coordinates are in.
//  What a step across the date line means is each caller's own rule: the
//  day hikes refuse one, and the trail graph reads it the short way round.
//

/// One box on the plane, and the Liang–Barsky test of a straight step
/// against it.
nonisolated struct SquareStepClip {
    let west: Double
    let south: Double
    let east: Double
    let north: Double

    /// Whether any of the step that runs `step.x` east and `step.y` north
    /// from `start` is inside the box, edges included. Liang–Barsky: the
    /// stretch of the step inside each of the four sides is narrowed in
    /// turn, and the answer is no as soon as none is left. A step that runs
    /// along an edge, or that only touches a corner, counts.
    func touches(from start: (x: Double, y: Double), step: (x: Double, y: Double)) -> Bool {
        let sides = [
            (direction: -step.x, room: start.x - west),
            (direction: step.x, room: east - start.x),
            (direction: -step.y, room: start.y - south),
            (direction: step.y, room: north - start.y),
        ]
        var entering = 0.0
        var leaving = 1.0
        for side in sides {
            if side.direction == 0 {
                // Running along this side's direction: inside it all the
                // way, or outside it all the way.
                guard side.room >= 0 else { return false }
                continue
            }
            let crossing = side.room / side.direction
            if side.direction < 0 {
                entering = max(entering, crossing)
            } else {
                leaving = min(leaving, crossing)
            }
            guard entering <= leaving else { return false }
        }
        return true
    }
}
