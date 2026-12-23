//
//  CommunityPhotoTarget.swift
//  OpenHikes
//
//  The hike a set of photographs is offered *to*, when the trail itself is
//  already in the community list: one saved from OpenStreetMap or from somebody
//  else's listing, a retread of one this hiker has published, or this hiker's
//  own published hike.
//
//  **The target is a string and not a `CKRecord.Reference`**, because a
//  reference has to point at a record and an OpenStreetMap trail has none.
//  ``CommunityIdentity`` is the one namespace for both.
//

import Foundation

/// The hike a photo contribution would be attached to. `Identifiable`, so that
/// the form is presented with `.sheet(item:)` and cannot be up without one.
nonisolated struct CommunityPhotoTarget: Equatable, Hashable, Identifiable, Sendable {
    var id: String { listingID }

    /// The listing's identity: a CloudKit record name, or
    /// ``CommunityIdentity/curated(relationID:)``.
    var listingID: String

    /// What the trail is called on the hiker's own copy, to name it on screen.
    /// It is not sent.
    var title: String

    /// Who published the trail. `nil` for an OpenStreetMap route and for the
    /// hiker's own hike.
    var authorName: String?

    /// Whether the trail these are joining is this hiker's own publication.
    /// Stored, because nothing else says it: ``authorName`` is also `nil` for
    /// an OpenStreetMap route and for somebody who shared without a name.
    var isYours = false

    /// Whether the trail came from OpenStreetMap.
    var isCurated: Bool { CommunityIdentity.isCurated(listingID) }
}

nonisolated extension CommunityPhotoTarget {
    /// The hike's *own* listing, for a walk this hiker published and has since
    /// added photographs to.
    ///
    /// A submission cannot be amended (``CommunitySchema``), and sharing again
    /// would make a **second** listing of the same trail. So the photographs
    /// join the listing that is there as a contribution.
    ///
    /// - Parameter listingID: ``Hike/communityListingID``. `nil` means that the
    ///   hike is not published, and there is nothing to add to.
    static func published(listingID: String?, title: String) -> Self? {
        guard let listingID else { return nil }
        return Self(listingID: listingID, title: title, authorName: nil, isYours: true)
    }
}
