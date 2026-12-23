//
//  DecimatedIndices+Keeping.swift
//  OpenHikesShared
//
//  The stride, around points a line must keep: the ends of pauses, for the
//  widget's line, the watch's package, the heights read from the elevation
//  squares and a link's line. Which points must be kept is each writer's
//  policy and stays with it.
//
//  The kept points come out of the budget, and the stride
//  (``decimatedIndices(count:maxPoints:)``) runs over the other points only.
//  Over the whole line it would spend points on ones that are kept anyway,
//  and the line would come in short of its budget.
//

/// Which of `count` points a line keeps when every one of `required` must be
/// among them, in ascending order.
///
/// A longer line than `maxPoints` comes back as exactly that many while
/// `required` leaves the stride two or more, and keeps its own ends. A caller
/// has to promise the stride those two: it keeps every point it is asked to
/// thin to fewer.
///
/// - Parameter required: indices in `0..<count`, all of them kept, however
///   many.
public func decimatedIndices(count: Int, maxPoints: Int, keeping required: Set<Int>) -> [Int] {
    let others = (0..<max(0, count)).filter { !required.contains($0) }
    let strided = decimatedIndices(count: others.count, maxPoints: maxPoints - required.count)
    return required.union(strided.map { others[$0] }).sorted()
}
