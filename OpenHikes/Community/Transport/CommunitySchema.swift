//
//  CommunitySchema.swift
//  OpenHikes
//
//  The public database's record types and fields, spelled once, with why they
//  are cut this way. The grants and indexes each type must have, and must not
//  have, are *The schema is the moderation gate* in `AGENTS.md`.
//
//  - **An upload and its publication are two types.** CloudKit grants per
//    type, never per field or record, so whoever may write an upload could
//    write its status. Only the `reviewer` role creates the published type.
//  - **An upload is write-once, for its author too.** A listing points at it
//    and not at a copy, so a later write would be served unreviewed.
//  - **An upload has no index, `___recordID` included.** Anybody may read one,
//    because a signed-out hiker opens what a listing names, so its unguessable
//    name is all that guards it before review. An index belongs to a type and
//    never to a role: any index lists every pending upload to everybody.
//  - **A first save adds a type or a field with every index**, and lets a
//    type's creator write it. So both are added by import, and the index list
//    is read again after every change (*Promoting a CloudKit field* in
//    `OPERATIONS.md`, which also says what is deployed).
//
//  `Scripts/trail-cells.sh` compiles this file, so it imports only Foundation.
//

import Foundation

/// Record type and field names for the public database.
///
/// A storage contract: a promoted field cannot be deleted, renamed or retyped.
/// A field has an index only where its comment names one (QUERYABLE, SORTABLE
/// or SEARCHABLE), and without it the query that uses it fails at run time
/// with `invalidArguments`.
nonisolated enum CommunitySchema {
    /// Whether an upload can have this name. Every build has sent them under a
    /// UUID, CloudKit's own or the draft's.
    static func isSubmissionName(_ name: String) -> Bool {
        // The framework reads a UUID up to a null character and no further.
        name.utf8.count == uuidLength && UUID(uuidString: name) != nil
    }

    private static let uuidLength = 36

    /// What a hiker uploads: written once, then fetched by record name and
    /// never queried. The role's `WRITE` is what a reviewer's decline, takedown,
    /// ``CommunityPublishing/keepOnlyPhotos(_:of:submissionID:staging:)`` and
    /// ``CommunityPublishing/publish(_:reviewed:)`` need.
    static let submissionType = "CommunityHikeSubmission"
    /// What a reviewer publishes, and the only hike type the browse path
    /// queries. No query needs `___recordID` QUERYABLE here, but the Console
    /// adds that index by default, so an export may show it. It lists only what
    /// anybody can find.
    static let listingType = "CommunityHike"
    /// The reviewer's queue, one notice per upload: a type of its own because
    /// an upload must not be indexed.
    ///
    /// `___recordID` is QUERYABLE, to list the queue, and `___createTime`
    /// SORTABLE, because the server stamps it and a client's own date could
    /// jump the queue. Both are safe only while the `reviewer` role alone may
    /// read this type: a query returns the rows its caller may read.
    static let noticeType = "CommunitySubmissionNotice"
    /// Photographs offered to a trail that is already here: write-once, never
    /// queried and without an index, as ``submissionType`` is.
    static let photoSubmissionType = "CommunityPhotoSubmission"
    /// What a reviewer publishes from one of those. It never changes the
    /// listing it is about, so ``Listing/photoCount`` counts the author's own
    /// photographs, and contributed ones are found by opening the hike.
    static let contributionType = "CommunityPhotoContribution"
    // periphery:ignore - written and read only by the tool behind
    // `Scripts/trail-cells.sh`, which compiles this file, for builds v1.5-1 to
    // v1.7-1. The app reads its squares from the tile server.
    /// One square of OpenStreetMap's day hikes, of the hiking-routes layer, of
    /// the places or of the trail graph, fetched by the name its grid gives it
    /// (``TrailCellGrid``, ``RouteSquareGrid``, ``PlaceSquareGrid``,
    /// ``TrailGraphSquareGrid``).
    ///
    /// Only the `reviewer` role writes one, because a square is drawn on a
    /// hiker's map with the trust a published listing has. Nothing queries
    /// one, so it has no index.
    static let trailCellType = "CuratedTrailCell"
    // periphery:ignore - the tool's, as ``trailCellType`` is.
    /// What one set of those squares covers: a single record a set, under its
    /// grid's `manifestRecordName`, with the squares' grants and no index.
    static let trailManifestType = "CuratedTrailManifest"

    // periphery:ignore - the tool's, as ``trailCellType`` is.
    /// Fields on ``trailCellType``.
    enum TrailCell {
        /// The square's file (``TrailCellFile``, ``RouteSquareFile``,
        /// ``PlaceSquareFile`` or ``TrailGraphSquareFile``), as an asset for
        /// the reason ``Submission/route`` is one.
        static let routes = "routes"
        /// SHA-256 of the file's body, in hex, so that an upload can skip a
        /// square that has not changed. No build of the app reads it.
        static let digest = "digest"
    }

    // periphery:ignore - the tool's, as ``trailCellType`` is.
    /// Fields on ``trailManifestType``.
    enum TrailManifest {
        /// When the squares were built.
        static let builtAt = "builtAt"
        /// How many squares there are.
        static let cellCount = "cellCount"
        /// Every square's record name, one a line, as an asset. The type has
        /// no index, so this is the only list of which squares exist, and what
        /// lets the tool delete one. No build of the app asks for it.
        static let cells = "cells"
        /// `1` when the squares were built from the whole planet, so that a
        /// square with no record has nothing in it. With anything else a build
        /// reads none of them and asks Overpass, which is how `prune` retires
        /// a set.
        static let complete = "complete"
        /// When the OpenStreetMap data the squares were built from was current.
        static let osmTimestamp = "osmTimestamp"
        /// How many routes the squares hold between them.
        static let routeCount = "routeCount"
    }

    /// A hike shared by link, which no reviewer sees: fetched by name and never
    /// queried.
    ///
    /// Its name is all that keeps it private (``HikeLink/makeID()``), so it has
    /// no index, `___recordID` and `___createdBy` included. `_world` reads it,
    /// because whoever opens a link may have no account. `_creator` writes it,
    /// for *Stop Sharing Link*, and the `reviewer` role, for a takedown.
    static let linkType = "HikeLink"

    /// Fields on ``linkType``.
    enum Link {
        /// The JSON openhikes.app reads. Its contract is ``HikeLinkDocument``.
        static let document = "document"
    }

    /// Fields on ``submissionType``.
    enum Submission {
        static let title = "title"
        static let authorName = "authorName"
        static let trackDescription = "trackDescription"
        static let hikeDate = "hikeDate"
        static let distanceMeters = "distanceMeters"
        /// The route, as JSON. An asset, because a record's fields have to add
        /// up to under a megabyte and a day's recording is several.
        static let route = "route"
        /// The same line thinned to about a kilobyte (``CommunityRouteOutline``).
        /// A field and not an asset, so that a page of listings can be drawn
        /// from one fetch of this alone.
        ///
        /// It needs no index: that fetch is by the record names listings carry.
        /// Absent on early uploads and on a route too short to draw. Publishing
        /// writes it again from the reviewed route where the two differ.
        static let routeOutline = "routeOutline"
        /// The photographs, in the order ``photoPins`` describes them.
        static let photos = "photos"
        /// Each photograph's capture time and coordinate, as JSON in the order
        /// of ``photos``, because an asset carries no metadata of its own.
        static let photoPins = "photoPins"
        /// Where the sender says the route starts. The listing's comes from the
        /// reviewed route.
        static let startLocation = "startLocation"
    }

    /// Fields on ``noticeType``, of which exactly one is set.
    ///
    /// References and nothing copied: any signed-in account may create a notice,
    /// so a title on one would be a stranger's claim. The queue reads the upload
    /// itself and drops a notice that names none.
    enum Notice {
        /// The hike submission this notice is about.
        static let submission = "submission"
        /// The photo submission this notice is about. A second field and not a
        /// second type, because every launch that opens the *Community* tab
        /// asks for the queue, and two types would be two queries.
        static let photoSubmission = "photoSubmission"

        /// The record name a notice is saved under, for either kind of upload.
        ///
        /// Derived, so that a retry after a lost answer collides with the first
        /// notice instead of queueing the upload twice
        /// (``CloudKitCommunityTransport/queueForReview(_:submissionID:)``).
        /// Changing it queues a second notice for an upload being retried. The
        /// prefix keeps it clear of the leading underscore CloudKit reserves.
        static func recordName(forSubmission submissionID: String) -> String {
            "notice-\(submissionID)"
        }
    }

    /// Fields on ``photoSubmissionType``.
    ///
    /// No title, description, route or distance: the trail has them already, and
    /// they are not a contributor's to send.
    enum PhotoSubmission {
        /// The trail these belong to, as a ``CommunityIdentity``. A string and
        /// not a reference, because an OpenStreetMap route has no record here.
        static let listing = "listing"
        static let authorName = "authorName"
        /// The day the photographs were taken.
        static let takenOn = "takenOn"
        /// The photographs, in the order ``photoPins`` describes them.
        static let photos = "photos"
        /// The same payload as ``Submission/photoPins``.
        static let photoPins = "photoPins"
        /// Where the photographs were taken, for the reviewer's map.
        static let location = "location"
    }

    /// Fields on ``contributionType``, copied from the photo submission because a
    /// query filters only on fields of the type it asks.
    enum Contribution {
        /// The trail these were published onto, as ``PhotoSubmission/listing``
        /// names it. QUERYABLE, so that opening a hike finds them.
        static let listing = "listing"
        /// The upload holding the assets. QUERYABLE, for the reason
        /// ``Listing/submission`` is and as safely: without it a contributor's
        /// screen says *waiting for review* for good.
        static let photoSubmission = "photoSubmission"
        static let authorName = "authorName"
        /// The contributor, as ``Listing/authorID`` is the author, and without
        /// an index for the same reason. Blocking the hike's author does not
        /// reach a contributor, so a set without one is dropped.
        static let authorID = "authorID"
        static let photoCount = "photoCount"
        /// When it was published. SORTABLE, so that a hike's sets are in the
        /// same order on every screen.
        static let publishedAt = "publishedAt"

        /// The record name `photoSubmissionID` is published under, on the terms
        /// of ``Listing/recordName(forSubmission:)``.
        static func recordName(forSubmission photoSubmissionID: String) -> String {
            "contribution-\(photoSubmissionID)"
        }
    }

    /// Fields on ``listingType``, which repeat what the submission holds because
    /// a query filters and sorts only on fields of the type it asks.
    enum Listing {
        /// The submission this was published from. QUERYABLE, so that an
        /// author's device can ask whether its own upload is live.
        ///
        /// Safe, because the query needs a name only the author holds and finds
        /// a record anybody can find by place or title. A reference and not a
        /// copy, which would have a reviewer's phone upload a stranger's
        /// photographs again.
        static let submission = "submission"
        /// SEARCHABLE, for the search by name.
        static let title = "title"
        static let authorName = "authorName"
        static let hikeDate = "hikeDate"
        static let distanceMeters = "distanceMeters"
        static let photoCount = "photoCount"
        /// Where the route starts. QUERYABLE and SORTABLE: the search near a
        /// place filters on it and sorts by the distance from that place.
        static let location = "location"
        /// SORTABLE, the order of a search by name.
        static let publishedAt = "publishedAt"
        /// The submission's creator as CloudKit stamped it, which
        /// ``CommunityPublishing/publish(_:reviewed:)`` copies here. A block is
        /// keyed on it, because a hiker types ``authorName`` freely and cannot choose
        /// this, and a listing without one is dropped
        /// (``CommunityListing/init(record:)``).
        ///
        /// It has no index, or anybody could list one person's hikes. Blocking
        /// needs none: it is applied on the device (``CommunityBlockList``).
        static let authorID = "authorID"

        /// The record name `submissionID` is published under, so that publishing
        /// again after a lost answer collides with the listing that is there.
        /// Changing it lets a retry across the update make a second.
        ///
        /// Earlier listings have other names, so only ``submission`` says
        /// whether an upload is published.
        static func recordName(forSubmission submissionID: String) -> String {
            "listing-\(submissionID)"
        }
    }
}
