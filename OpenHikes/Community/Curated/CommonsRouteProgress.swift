//
//  CommonsRouteProgress.swift
//  OpenHikes
//
//  How a curated route's Wikimedia Commons photographs are coming along,
//  told to the preview while they come.
//
//  The question takes a while: up to ``CommonsTrailPhotos/maximumAreas``
//  geosearches one after another, then the file details, then a dozen
//  thumbnails a few at a time, which is ten or twenty seconds on a slow
//  connection. The preview used to say nothing until the last thumbnail had
//  landed. Two facts are worth telling it sooner, and nothing else is.
//
//  - **How many are coming**, once the file details are in. Never earlier:
//    the pick is spread over the whole route, so no stretch's answer settles
//    it before the last one's, and until then the preview says only that it
//    is looking. A thumbnail that does not arrive costs its own photograph,
//    so the count can fall and never rises.
//  - **Each photograph as it lands**, in whatever order the parallel
//    downloads finish, with its place in the pick, so the preview can show
//    them in walking order without waiting for the slowest. See
//    ``CommonsPhotoArrivals``, which puts them back in order.
//
//  Not how many stretches have been searched: that is the app's own
//  bookkeeping, and nothing a hiker could read anything from.
//

nonisolated enum CommonsRouteProgress: Equatable, Sendable {
    /// The photograph at `slot` of the pick, counted in walking order, has
    /// arrived, or did not arrive, as `nil`. Never before ``picked(_:)``.
    case landed(slot: Int, photo: CommonsPhoto?)
    /// The photographs to show are picked: this many, none downloaded yet.
    case picked(Int)
}
