//
//  CommunityPhotoPayload.swift
//  OpenHikes
//
//  The `Sendable` values a set of contributed photographs travels as: up to the
//  public database, through a reviewer's queue, and back down onto the hike it
//  belongs to. They follow `CommunityPayload.swift`'s, one for one.
//
//  **A contribution carries its own author**, the creator CloudKit stamped on
//  it. ``CommunityBlockList`` is keyed on that, so blocking the hike's author
//  does not hide somebody else's photographs, and blocking the person who sent
//  them does. Why it is a record of its own is in ``CommunitySchema``.
//

import Algorithms
import CoreLocation
import Foundation

/// A set of photographs offered to a hike that already exists, ready to upload.
/// File URLs and not `Data`, because CloudKit takes an asset as a file.
nonisolated struct CommunityPhotoDraft: Sendable {
    /// ``CommunitySubmissionDraft/submissionID``, for these.
    var submissionID = UUID().uuidString
    /// The hike these belong to.
    var target: CommunityPhotoTarget
    /// The hiker's own copy of the walk, which names the staging directory.
    var hikeID: UUID
    /// What to publish them under: ``SettingsKey/communityAuthorName``, as for
    /// a shared hike.
    var authorName: String
    /// The hike's date, which a queue row can show without downloading
    /// anything.
    var takenOn: Date
    /// Where each photograph was taken, in ``photoFileURLs`` order.
    var photoPins: [CommunityPhotoPin]
    /// The re-encoded copies, staged under ``stagingDirectory``.
    var photoFileURLs: [URL]
    /// The directory the publisher created for this attempt and deletes on
    /// every exit (``CommunityStaging``).
    var stagingDirectory: URL

    /// Where on the trail these pictures were taken: the first one that has a
    /// place, because a centroid can be a hillside nobody stood on. `nil` when
    /// none has one.
    var startCoordinate: CLLocationCoordinate2D? {
        photoPins.firstNonNil(\.coordinate)
    }
}

/// A contribution waiting for a person to look at it, with everything the
/// published record needs, so that **what the reviewer saw is what gets
/// published**.
nonisolated struct CommunityPendingPhotos: Identifiable, Hashable, Sendable {
    /// The *notice* record's name, which is what
    /// ``CommunityPublishing/publishPhotos(_:)`` deletes when it is done.
    var id: String
    /// The `CommunityPhotoSubmission` record the pictures are on.
    var photoSubmissionID: String
    /// The listing these are aimed at, in ``CommunityIdentity``'s namespace.
    var listingID: String
    /// What the hiker typed as a credit, which may be empty.
    var authorName: String
    /// The submission's creator, as CloudKit knows them. Never shown, and what
    /// a block is keyed on.
    var authorID: String
    var takenOn: Date
    /// How many photographs went with it. Zero until the review screen fetches
    /// them, because the queue is read without its assets.
    var photoCount: Int
    var latitude: Double
    var longitude: Double
    /// When the notice reached the queue, stamped by the server.
    var noticedAt: Date

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Whether these are offered to an OpenStreetMap route.
    var isCurated: Bool { CommunityIdentity.isCurated(listingID) }

    /// The listing the review screen hands the map, which needs one to key the
    /// pins on.
    ///
    /// Its ``CommunityListing/id`` is the queue entry's and names no published
    /// record, and its title is the credit. Nothing draws a row from it.
    var prospectiveListing: CommunityListing {
        CommunityListing(
            id: id,
            submissionID: photoSubmissionID,
            title: authorName,
            authorName: authorName,
            authorID: authorID,
            hikeDate: takenOn,
            distanceMeters: 0,
            photoCount: photoCount,
            latitude: latitude,
            longitude: longitude,
            publishedAt: noticedAt
        )
    }
}

/// Photographs somebody other than the hike's author published onto it,
/// downloaded and ready to draw. One value per *contribution*, because the
/// credit, the author and the two record names are the set's.
nonisolated struct CommunityPhotoContribution: Identifiable, Hashable, Sendable, CommunityReviewSubject {
    static let uploadKind = CommunityUploadKind.photos

    /// The `CommunityPhotoContribution` record's name, which a takedown deletes
    /// and a report quotes.
    var id: String
    /// The `CommunityPhotoSubmission` behind it, which holds the assets and
    /// which a takedown deletes too.
    var photoSubmissionID: String
    /// What the contributor asked to be credited as, which may be empty.
    var authorName: String
    /// The creator CloudKit stamped on the submission. Never shown, and what
    /// ``CommunityBlockList`` keys on.
    var authorID: String
    /// When a reviewer published it. Sets follow the hike's own photographs,
    /// oldest first.
    var publishedAt: Date
    /// Where each photograph was taken, in ``photoFileURLs`` order.
    var photoPins: [CommunityPhotoPin]
    /// The downloaded copies, owned by the screen that asked for them.
    var photoFileURLs: [URL]
    /// How many photographs the submission carries
    /// (``CommunityReviewSubject/hasEveryPhoto``).
    var photosOnRecord: Int = 0

    /// Who these photographs belong to, carried onto every one of them.
    var galleryAttribution: CommunityPhotoAttribution? {
        CommunityPhotoAttribution(
            contributionID: id,
            photoSubmissionID: photoSubmissionID,
            credit: credit,
            authorID: authorID
        )
    }

    /// What to put beside a photograph from this set, or `nil` when the
    /// contributor asked for no credit.
    var credit: String? {
        authorName.isEmpty ? nil : authorName
    }
}

/// Who a contributed photograph belongs to, and the two record names that stand
/// for it. Absent on the hike author's own.
///
/// One value and not four optional fields, because a credit with no author id
/// is a photograph nobody can block.
nonisolated struct CommunityPhotoAttribution: Equatable, Hashable, Sendable {
    /// The published contribution record's name.
    var contributionID: String
    /// The submission behind it.
    var photoSubmissionID: String
    /// What to show beside the picture, or `nil` for a contributor who asked
    /// for no credit.
    var credit: String?
    /// The contributor, as CloudKit knows them. Never shown, and what a block
    /// is keyed on.
    var authorID: String
}
