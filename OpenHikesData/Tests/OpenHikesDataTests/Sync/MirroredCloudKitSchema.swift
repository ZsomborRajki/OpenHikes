//
//  MirroredCloudKitSchema.swift
//  OpenHikesTests
//

import Foundation

/// The mirrored half of the schema, written down.
///
/// The unmirrored sidecar — ``HikeLocalState`` — is deliberately absent, and
/// ``MirroredCloudKitSchemaTests`` asserts its absence: a device-local row
/// reaching CloudKit is the bug the store split exists to prevent, so it is
/// worth failing for rather than merely not listing.
enum MirroredCloudKitSchema {
    /// One `@Model` in the mirrored store, as the Console will show it.
    struct RecordType: Equatable, Sendable {
        /// The model type's name. `CD_` prefixed, this is the CloudKit record
        /// type.
        var entity: String
        /// Every stored attribute, sorted. `@Transient` properties are not
        /// here, because they are not in the schema either.
        var attributes: [String]
        /// Every relationship, sorted. A to-one becomes a reference field; a
        /// to-many is carried by the inverse rather than by a field of its
        /// own, which is why these are listed apart from ``attributes``.
        var relationships: [String]
    }

    /// Everything the mirrored store declares today.
    ///
    /// Sorted, and exhaustive: the test compares this against the live
    /// `Schema` built from ``OpenHikesSchema/hikeModels`` field for field.
    static let recordTypes: [RecordType] = [
        RecordType(
            entity: "Hike",
            attributes: [
                "author",
                "autoFollowEnabled",
                "commonsPhotosAsked",
                "communityListingID",
                "communityPhotoContributionID",
                "communityPhotoSubmissionID",
                "communitySubmissionID",
                "customName",
                "date",
                "difficultyMetersByGrade",
                "distanceMeters",
                "drawnRouteData",
                "durationSeconds",
                "id",
                "importedAuthorName",
                "importedFromListingID",
                "isRecording",
                "keywords",
                "originalRoute",
                "photos",
                "rawRoute",
                "route",
                "routeBorderHex",
                "routeEditData",
                "routeLinePatternID",
                "routeWidth",
                "surfaceMetersByCategory",
                "symbol",
                "tintHex",
                "title",
                "trackDescription",
            ],
            relationships: ["trailPoints", "walks"]
        ),
        RecordType(
            entity: "HikeWalk",
            attributes: [
                "activeSeconds",
                "coveredIntervals",
                "endReasonID",
                "endedAt",
                "furthestDistanceMeters",
                "hikeID",
                "id",
                "routeDistanceMeters",
                "routeRevision",
                "startedAt",
            ],
            relationships: ["hike"]
        ),
        RecordType(
            entity: "HikeShareLink",
            attributes: [
                "createdAt",
                "digest",
                "hikeID",
                "isConfirmed",
                "linkID",
            ],
            relationships: []
        ),
        RecordType(
            entity: "TrailPoint",
            attributes: [
                "createdAt",
                "hikeID",
                "id",
                "latitude",
                "longitude",
                "name",
                "note",
                "osmElementID",
                "osmElementType",
                "osmFacts",
                "osmWikidata",
                "symbolID",
            ],
            relationships: ["hike"]
        ),
    ]
}
