//
//  CommonsRouteProgress.swift
//  OpenHikes
//
//  How a curated route's Wikimedia Commons photographs are coming along. The
//  question takes ten or twenty seconds on a slow connection.
//
//  The preview is told **how many are coming** once the file details are in,
//  and never earlier: the pick is spread over the whole route, so nothing
//  settles it before the last stretch's answer. The count can fall, when a
//  thumbnail does not arrive, and never rises. And it is told of **each
//  photograph as it lands**, in whatever order the downloads finish:
//  ``CommonsPhotoArrivals`` puts them back in walking order.
//

nonisolated enum CommonsRouteProgress: Equatable, Sendable {
    /// The photograph at `slot` of the pick, counted in walking order, has
    /// arrived, or did not, as `nil`. Never before ``picked(_:)``.
    case landed(slot: Int, photo: CommonsPhoto?)
    /// The photographs to show are picked: this many, none downloaded yet.
    case picked(Int)
}
