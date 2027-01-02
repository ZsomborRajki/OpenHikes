//
//  CommunityPendingSubmission.swift
//  OpenHikes
//
//  One entry in the reviewer's queue: a submission somebody has sent and nobody
//  has looked at yet.
//
//  **What the reviewer looked at is what gets published.** This holds the words
//  and the dates the listing will have, read when the queue was built, and
//  ``CommunityPublishing/publish(_:reviewed:)`` writes them as they are. The
//  length and the start here are the sender's claims: the listing takes its own
//  from the route that was reviewed.
//
//  **``CommunityPendingSubmission/authorID`` is the submission's
//  `creatorUserRecordID`**, which CloudKit stamps and no client can set. A
//  listing without it is published and invisible
//  (``CommunityListing/init(record:)``).
//
//  **``CommunityPendingSubmission/prospectiveListing`` has the queue entry's
//  id**, which names no published record. It is right for drawing a line on the
//  map, and wrong for a *Save*, a *Report* or a ``Hike/importedFromListingID``.
//

import CoreLocation
import Foundation

/// A submission waiting for a person to look at it, built by
/// ``CommunityPublishing/reviewQueue()`` from a notice and the submission it
/// points at. The text is bounded on the way in, because a stranger wrote it.
nonisolated struct CommunityPendingSubmission: Identifiable, Hashable, Sendable {
    /// The *notice* record's name, which is this queue entry's identity and
    /// what ``CommunityPublishing/publish(_:reviewed:)`` deletes when it is done.
    var id: String
    /// The submission this is about.
    var submissionID: String
    var title: String
    /// What the hiker typed as a credit, which may be empty.
    var authorName: String
    /// The submission's creator, as CloudKit knows them. Never shown.
    var authorID: String
    /// What the hiker wrote about the walk, or empty.
    var trackDescription: String
    var hikeDate: Date
    var distanceMeters: Double
    var photoCount: Int
    var latitude: Double
    var longitude: Double
    /// When the notice reached the queue: the server's `___createTime`, so that
    /// nothing can backdate itself to the front.
    var noticedAt: Date

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// The listing publishing this would create, for the map behind the review
    /// screen, which is keyed on one. This file's header says what its
    /// ``CommunityListing/id`` may be used for.
    var prospectiveListing: CommunityListing {
        CommunityListing(
            id: id,
            submissionID: submissionID,
            title: title,
            authorName: authorName,
            authorID: authorID,
            hikeDate: hikeDate,
            distanceMeters: distanceMeters,
            photoCount: photoCount,
            latitude: latitude,
            longitude: longitude,
            publishedAt: noticedAt
        )
    }
}
