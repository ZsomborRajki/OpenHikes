//
//  SquareStepClip.swift
//  OpenHikes
//
//  Whether a straight step passes through a box, for the two readers of the
//  squares that stand in for Overpass's box, which finds a way by any segment
//  that crosses it and not only by a node inside: the day hikes' search and the
//  trail graph's regions.
//
//  What a step across the date line means is each caller's own rule: the day
//  hikes refuse one, and the trail graph reads it the short way round.
//

/// One box on the plane, in the units of the caller's coordinates.
nonisolated struct SquareStepClip {
    let west: Double
    let south: Double
    let east: Double
    let north: Double

    /// Whether any of the step that runs `step.x` east and `step.y` north from
    /// `start` is inside the box, by Liang–Barsky. A step that runs along an
    /// edge, or that only touches a corner, counts.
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
                // Running along this side: inside it all the way, or outside
                // it.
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
