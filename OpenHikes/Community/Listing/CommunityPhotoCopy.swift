//
//  CommunityPhotoCopy.swift
//  OpenHikes
//
//  What copying a community hike's photographs into the saved copy came to:
//  what landed, what did not, and what a second attempt needs from the first.
//
//  The hike is committed first, and a photograph that will not copy costs
//  itself (``CommunityImport``). So the hiker has to be told and offered the
//  rest: saving the trail again only answers that it is already in the library.
//

import Foundation

/// The photographs of one community hike that are on the saved copy, and the
/// ones that did not make it.
nonisolated struct CommunityPhotoCopy: Equatable, Sendable {
    /// One photograph of a shared trail: which set it is in, and where in that
    /// set. By position, because a coordinate and a time cannot tell two
    /// pictures of one summit apart. Only ever compared against the detail it
    /// was read from.
    struct Source: Hashable, Sendable {
        /// `nil` for the author's own submission, a contribution's
        /// ``CommunityPhotoContribution/id``, or
        /// ``CommunityPhotoCopy/commonsSet``.
        let contributionID: String?
        let index: Int
    }

    /// The set a curated route's Wikimedia Commons photographs are recorded
    /// under. It cannot collide with a published set's name, which ends in a
    /// UUID.
    static let commonsSet = "wikimedia-commons"

    /// On the saved hike, from this attempt or an earlier one. A retry leaves
    /// these out, so nothing is copied twice, and one the hiker has since
    /// removed stays removed.
    private(set) var copied: Set<Source> = []

    /// Tried, and not on the saved hike.
    ///
    /// Not a set whose pins and files disagree
    /// (``CommunityHikeDetail/isConsistent``): a retry would leave it out too,
    /// and the button could never work.
    private(set) var failed: Set<Source> = []

    /// The author's place ids, to the ids of the saved hike's copies. Carried
    /// because the copies were made under fresh ids, which a retry cannot work
    /// out.
    let places: [UUID: UUID]

    init(places: [UUID: UUID]) {
        self.places = places
    }

    var isComplete: Bool { failed.isEmpty }

    /// A fresh attempt at what is still missing.
    func retrying() -> Self {
        var next = self
        next.failed = []
        return next
    }

    /// One photograph still to copy: where it is recorded, its pin and its
    /// file.
    typealias Pending = (source: Source, pin: CommunityPhotoPin, url: URL)

    /// The photographs of one set that are not on the hike yet. Numbered before
    /// anything is left out, so a photograph keeps its position.
    ///
    /// - Parameter contributionID: `nil` for the author's own submission.
    func pending(
        _ photos: some Sequence<(CommunityPhotoPin, URL)>,
        from contributionID: String?
    ) -> [Pending] {
        photos.enumerated().compactMap { index, photo in
            let source = Source(contributionID: contributionID, index: index)
            return copied.contains(source) ? nil : (source, photo.0, photo.1)
        }
    }

    /// Records an attempt at `photos`: what `landed` is on the hike, and every
    /// other one failed.
    mutating func attempted(_ photos: [Pending], landed: Set<Source>) {
        for (source, _, _) in photos {
            if landed.contains(source) {
                failed.remove(source)
                copied.insert(source)
            } else {
                failed.insert(source)
            }
        }
    }
}
