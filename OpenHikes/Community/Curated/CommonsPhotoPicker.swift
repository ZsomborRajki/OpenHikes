//
//  CommonsPhotoPicker.swift
//  OpenHikes
//
//  Which few of many Commons photographs to show, spread over the places they
//  were taken. ``CommonsTrailPhotos`` spreads them along a route and
//  ``CommonsAreaPhotos`` over a grid.
//

import Algorithms

/// A photograph known by its Commons page.
nonisolated protocol CommonsPaged {
    var pageID: Int { get }
}

nonisolated struct CommonsPhotoPicker<Photo: CommonsPaged, Bucket: Hashable> {
    let limit: Int
    /// The stretch or the cell a photograph stands on.
    let bucket: (Photo) -> Bucket
    /// Whether the first of two is the one to show, wherever they stand.
    let isBetter: (Photo, Photo) -> Bool
    /// Whether the first of two is the one a bucket they share offers first.
    /// Asked in ``spread(_:)`` alone: a gap is filled by ``isBetter``.
    let isBetterInBucket: (Photo, Photo, Bucket) -> Bool
    /// The order the answer is returned in.
    let isShownBefore: (Photo, Photo) -> Bool

    /// At most ``limit`` of `photos`: the best of each bucket, then the best
    /// of the rest.
    func spread(_ photos: [Photo]) -> [Photo] {
        guard limit > 0 else { return [] }
        guard photos.count > limit else { return photos.sorted(by: isShownBefore) }
        // A grid can have more cells than there are places.
        var picked = Dictionary(grouping: photos, by: bucket)
            .compactMap { bucket, members in members.min { isBetterInBucket($0, $1, bucket) } }
            .min(count: limit, sortedBy: isBetter)
        if picked.count < limit {
            // `min(count:)` rather than a sort and a `prefix`: the rest can be
            // most of what every search found, and only the room left is kept.
            let taken = Set(picked.map(\.pageID))
            let rest = photos.filter { !taken.contains($0.pageID) }
            picked += rest.min(count: limit - picked.count, sortedBy: isBetter)
        }
        return picked.sorted(by: isShownBefore)
    }

    /// At most ``limit`` of `photos`, spread as ``spread(_:)`` spreads them,
    /// with what ``CommonsAuthorBudget`` holds back offered only to the
    /// buckets nothing chosen stands on.
    ///
    /// - Parameter authors: Who took each file, by page id, for the files
    ///   whose page names somebody.
    func chosen(_ photos: [Photo], authors: [Int: String]) -> [Photo] {
        let (preferred, heldBack) = CommonsAuthorBudget.partition(photos.sorted(by: isBetter)) { photo in
            authors[photo.pageID]
        }
        let first = spread(preferred)
        guard first.count < limit else { return first }
        let covered = Set(first.map(bucket))
        let gaps = Dictionary(grouping: heldBack, by: bucket)
            .filter { !covered.contains($0.key) }
            .values
            .compactMap { $0.min(by: isBetter) }
            .min(count: limit - first.count, sortedBy: isBetter)
        return (first + gaps).sorted(by: isShownBefore)
    }
}
