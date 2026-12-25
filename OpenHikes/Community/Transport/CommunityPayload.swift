//
//  CommunityPayload.swift
//  OpenHikes
//
//  The `Sendable` values that cross between the store, the transport and the
//  screens, and the JSON the two asset fields hold. A `Hike` cannot leave the
//  main actor and a `CKRecord` must not reach a view, so neither does.
//

import CoreLocation
import Foundation
import OpenHikesData

/// One photograph's place in a shared hike. An asset carries nothing but bytes,
/// so a pin is matched to its photograph by index.
nonisolated struct CommunityPhotoPin: Codable, Hashable, Sendable {
    var capturedAt: Date
    var latitude: Double?
    var longitude: Double?
    /// The ``CommunityPlace/id`` of the shared hike's place this is a
    /// photograph of, or `nil`. Always `nil` on a contribution, whose trail and
    /// places are somebody else's.
    var placeID: UUID?

    init(capturedAt: Date, coordinate: CLLocationCoordinate2D?, placeID: UUID? = nil) {
        self.capturedAt = capturedAt
        latitude = coordinate?.latitude
        longitude = coordinate?.longitude
        self.placeID = placeID
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// One photograph a reviewer kept, on its way back onto the submission.
///
/// ``CommunitySchema/Submission/photos`` and
/// ``CommunitySchema/Submission/photoPins`` describe each other by index, and
/// removing one renumbers the rest. So both fields are rebuilt from one array
/// of these: filtered apart, a photograph can end up with another's coordinate.
nonisolated struct CommunityKeptPhoto: Hashable, Sendable {
    var pin: CommunityPhotoPin
    var fileURL: URL
}

/// One photograph with a place on the trail, as the map draws a pin from it.
nonisolated struct CommunityPreviewPhoto: Identifiable, Hashable, Sendable {
    /// Which photograph of the hike this is, counting the ones with no place.
    /// Its identity, because two pictures of one summit share a coordinate.
    var index: Int
    var latitude: Double
    var longitude: Double
    var capturedAt: Date
    /// The downloaded file, deleted with the screen that downloaded it. The
    /// pins are retired by the calls that retire the line
    /// (``CommunityMapPreview/closed(_:)``).
    var fileURL: URL

    var id: Int { index }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// A request that the map open one community photo pin's callout, tokened as
/// ``PinSelection`` is, so that asking twice is two requests.
///
/// Named by the downloaded file and never by ``CommunityPreviewPhoto/index``:
/// contributions can land after the first Commons photographs and move them
/// along.
nonisolated struct CommunityPhotoPinSelection: Equatable, Sendable {
    let file: URL
    let token: Int
}

/// One photograph of a shared hike, as its gallery pages through them. Unlike
/// ``CommunityPreviewPhoto`` it includes the ones with no place, so that a tile
/// in the strip opens its own page.
nonisolated struct CommunityGalleryPhoto: Identifiable, Hashable, Sendable {
    /// Which photograph of the hike this is, and its identity: its position in
    /// ``CommunityHikeDetail/galleryPhotos``, across every source. A map pin of
    /// the same picture has the same number.
    var index: Int
    /// Where and when it was taken, or `nil` when nobody knows.
    var pin: CommunityPhotoPin?
    var fileURL: URL
    /// Who contributed this picture, or `nil` when it is the hike's own, which
    /// is credited, reported, blocked and taken down as the hike. A contributed
    /// one has records of its own for all four.
    var contribution: CommunityPhotoAttribution?
    /// Who took this picture and its license, for one from Wikimedia Commons.
    /// Never beside a ``contribution``: there is no record here to report,
    /// block or take down.
    var commons: CommonsPhotoCredit?

    var id: Int { index }

    var coordinate: CLLocationCoordinate2D? { pin?.coordinate }

    /// What to put beside the picture, or `nil` when it is the hike's own,
    /// whose author the screen already credits.
    var credit: String? { contribution?.credit ?? commons?.author }
}

/// What the route's asset holds.
nonisolated struct CommunityRouteDocument: Codable, Hashable, Sendable {
    var route: [RouteCoordinate]
    /// The places marked along the route. In the route's asset and not a field,
    /// so a build that does not know the key still reads the route. Decoded
    /// apart from the route, so a malformed list costs the places and never the
    /// walk.
    var places: [CommunityPlace]

    init(route: [RouteCoordinate], places: [CommunityPlace] = []) {
        self.route = route
        self.places = places
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        route = try container.decode([RouteCoordinate].self, forKey: .route)
        places = (try? container.decodeIfPresent([CommunityPlace].self, forKey: .places)) ?? []
    }
}

/// One place along a shared hike, as it is written into the route's asset.
///
/// Whatever names something is a string, because one enumeration case a
/// reader's build does not know would fail the whole decode. A stranger wrote
/// this: ``CommunityRoutePayload/places(_:)`` reads and bounds it.
nonisolated struct CommunityPlace: Codable, Hashable, Sendable {
    /// The author's own id for the place, which a photograph's
    /// ``CommunityPhotoPin/placeID`` names. Never kept on import.
    var id: UUID
    var latitude: Double
    var longitude: Double
    var name: String
    var symbol: String?
    var note: String
    var osmElementType: String?
    var osmElementID: Int64?
    /// OpenStreetMap's tags as they were read, for
    /// ``TrailPlaceFact/facts(in:)``. Optional because a place the hiker made
    /// has no such key, and a synthesized decode of a non-optional would refuse
    /// the whole list over it.
    var osmTags: [String: String]? // swiftlint:disable:this discouraged_optional_collection

    init(_ place: TrailPlace) {
        id = place.id
        latitude = place.latitude
        longitude = place.longitude
        name = place.name
        symbol = place.symbol?.rawValue
        note = place.note
        osmElementType = place.osm?.elementType
        osmElementID = place.osm?.elementID
        osmTags = place.osm.map { osm in
            Dictionary(osm.facts.map { ($0.kind.rawValue, $0.value) }) { first, _ in first }
        }
    }
}

/// Everything about a hike that is offered for publication, ready to upload.
/// The photographs are files, because CloudKit takes an asset as a file.
nonisolated struct CommunitySubmissionDraft: Sendable {
    /// The name the submission is saved under, made for this attempt, so that
    /// the hike can hold it before the upload begins
    /// (``CommunityUploadQueueing``).
    var submissionID = UUID().uuidString
    var hikeID: UUID
    var title: String
    var authorName: String
    var trackDescription: String?
    var hikeDate: Date
    var distanceMeters: Double
    var route: [RouteCoordinate]
    /// The places marked along the route. Every one of them goes.
    var places: [CommunityPlace] = []
    var photoPins: [CommunityPhotoPin]
    /// Re-encoded copies, in ``photoPins`` order, inside ``stagingDirectory``.
    var photoFileURLs: [URL]
    /// Where this attempt's asset files go, the route's JSON included.
    ///
    /// The caller makes one for every attempt and deletes it on every exit, so
    /// that no copy of the walk stays behind and two attempts never share a
    /// file (``CommunityPublisher``).
    var stagingDirectory: URL

    /// Where the route begins, which is what the listing is found by: a hiker
    /// searching near a place wants something to set off on from there.
    var startCoordinate: CLLocationCoordinate2D? {
        route.first?.clCoordinate
    }
}

/// A published hike as the browse list knows it: enough to draw a row.
///
/// It carries no route and no image. A page of routes is tens of megabytes, and
/// the file behind a queried `CKAsset` is in CloudKit's cache, which may delete
/// it at any time. Both come from the submission when a hike is opened.
nonisolated struct CommunityListing: CommunityBlockableRow, Identifiable, Hashable, Sendable {
    /// This hike's identity across the app, ``Hike/importedFromListingID``
    /// included: a CloudKit record name, or a curated route's
    /// ``CommunityIdentity/curated(relationID:)``.
    var id: String
    /// Where this came from, and the facts that exist only for that source.
    var origin: CommunityOrigin
    var title: String
    /// What the hiker typed when they shared it: a credit and never an identity
    /// (``CommunityOrigin/published(submissionID:authorID:)``). Empty for a
    /// curated route, where the screen credits OpenStreetMap's contributors.
    var authorName: String
    /// The day this was walked, or `nil` for a curated route.
    var hikeDate: Date?
    var distanceMeters: Double
    var photoCount: Int
    var latitude: Double
    var longitude: Double
    var publishedAt: Date

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// The submission behind this hike, or `nil` for a curated route.
    var submissionID: String? { origin.submissionID }

    /// Who may be blocked over this hike, or `nil` when there is nobody.
    var blockableAuthorID: String? { origin.blockableAuthorID }

    /// Whether this came from OpenStreetMap rather than from a hiker.
    var isCurated: Bool { origin.isCurated }

    /// The OpenStreetMap relation behind this hike, or `nil` when a person
    /// published it. A request about one listing routes on this and not on how
    /// ``id`` is spelled.
    var relationID: Int64? { origin.relationID }

    /// What OpenStreetMap says about this route, or `nil` for a published hike.
    var curatedFacts: CuratedTrailFacts? { origin.curatedFacts }

    /// How long this hike is, or `nil` while there is no line to measure.
    ///
    /// Only a curated row whose line has not come is `nil`: it stays in the
    /// list (``CuratedTrailSourcing/completed(_:)``) and fetches its line when
    /// it is opened. Its ``distanceMeters`` is zero until then, so a reader
    /// that shows a length reads this and never says *0 m*.
    var drawnDistanceMeters: Double? { distanceMeters > 0 ? distanceMeters : nil }
}

nonisolated extension CommunityListing {
    /// A published listing. The one way to build this case with both names its
    /// origin needs.
    init(
        id: String,
        submissionID: String,
        title: String,
        authorName: String,
        authorID: String,
        hikeDate: Date?,
        distanceMeters: Double,
        photoCount: Int,
        latitude: Double,
        longitude: Double,
        publishedAt: Date
    ) {
        self.init(
            id: id,
            origin: .published(submissionID: submissionID, authorID: authorID),
            title: title,
            authorName: authorName,
            hikeDate: hikeDate,
            distanceMeters: distanceMeters,
            photoCount: photoCount,
            latitude: latitude,
            longitude: longitude,
            publishedAt: publishedAt
        )
    }

    /// The listing a curated route is drawn as: no author, no date and no
    /// photographs.
    ///
    /// `editedAt` is the moment the row was fetched, not OpenStreetMap's last
    /// edit, which no request asks for. It is never shown.
    init(curated trail: CuratedTrail, editedAt: Date) {
        self.init(
            id: CommunityIdentity.curated(relationID: trail.relationID),
            origin: .openStreetMap(relationID: trail.relationID, facts: trail.facts),
            title: trail.name,
            authorName: "",
            hikeDate: nil,
            distanceMeters: trail.distanceMeters,
            photoCount: 0,
            latitude: trail.coordinate.latitude,
            longitude: trail.coordinate.longitude,
            publishedAt: editedAt
        )
    }
}

/// A shared hike's line on the map: faded, from its ``CommunityRouteOutline``,
/// or at full strength, from the whole route the open preview downloaded.
nonisolated struct CommunityRouteLine: Identifiable, Hashable, Sendable {
    /// The hike this line is, so a tap has somewhere to go.
    var listing: CommunityListing
    var coordinates: [RouteCoordinate]
    /// Whether this is the hike whose preview is open.
    var isPreviewed: Bool

    var id: String { listing.id }
}

/// A published hike's full contents, fetched when one is opened.
nonisolated struct CommunityHikeDetail: Sendable, CommunityReviewSubject {
    static let uploadKind = CommunityUploadKind.route

    var listing: CommunityListing
    var route: [RouteCoordinate]
    /// The places the author marked along the route, checked and bounded
    /// (``CommunityRoutePayload/places(_:)``). Their ids are the author's,
    /// which the photographs' ``CommunityPhotoPin/placeID`` name.
    var places: [TrailPlace] = []
    var trackDescription: String?
    var photoPins: [CommunityPhotoPin]
    /// Downloaded photographs, in ``photoPins`` order.
    var photoFileURLs: [URL]
    /// How many photographs the submission carries, which is more than
    /// ``photoFileURLs`` holds when a download lost one.
    ///
    /// A screen that rewrites the record's photographs has to ask
    /// ``hasEveryPhoto`` first: the rewrite is built from the copies on this
    /// device, and one that is missing would be deleted without anybody
    /// deciding it.
    var photosOnRecord: Int
    /// Photographs other hikers have published onto this trail, oldest set
    /// first.
    ///
    /// Kept apart from the submission's own, because ``keptPhotos(at:)``
    /// rewrites those, and a reviewer editing a hike must never reach a picture
    /// somebody else owns. They meet in ``galleryPhotos`` and ``previewPhotos``
    /// alone.
    var contributions: [CommunityPhotoContribution] = []
    /// Photographs from Wikimedia Commons taken along a curated route, in
    /// walking order. A set of its own, because nobody published them here:
    /// there is nothing to rewrite and nobody to block. Asked for on open,
    /// after the route.
    var commonsPhotos: [CommonsPhoto] = []

    /// This detail without the contributed sets a hiker may no longer see.
    ///
    /// A block or a takedown is decided over the open trail, after the sets
    /// were downloaded, so the filter is on the draw. It answers a whole detail
    /// because ``galleryPhotos`` and ``previewPhotos`` number the same pictures
    /// the same way. The submission's own photographs are not touched.
    ///
    /// - Parameters:
    ///   - authors: Blocked contributors, by
    ///     ``CommunityPhotoContribution/authorID``.
    ///   - removed: Contributions taken down this launch, by record name.
    func excluding(
        authors: Set<String>,
        contributions removed: Set<String>
    ) -> Self {
        guard !authors.isEmpty || !removed.isEmpty else { return self }
        var visible = self
        visible.contributions = contributions.filter { contribution in
            !authors.contains(contribution.authorID) && !removed.contains(contribution.id)
        }
        return visible
    }

    /// The hike's own photographs are credited, reported, blocked and taken
    /// down as the hike.
    var galleryAttribution: CommunityPhotoAttribution? { nil }

    /// The photographs that know where they were taken, ready for the map.
    /// Empty when the pins and the files disagree (``isConsistent``): a pin
    /// might then be about the picture next to it.
    var previewPhotos: [CommunityPreviewPhoto] {
        ownPreviewPhotos + contributedPreviewPhotos + commonsPreviewPhotos
    }

    /// The hike author's own photographs with a place: what the review screen
    /// draws, because a reviewer edits that submission alone.
    var ownPreviewPhotos: [CommunityPreviewPhoto] { previewPhotos(startingAt: 0) }

    /// Everybody else's photographs with a place, numbered as the gallery
    /// numbers them, so that a pin opens its own page.
    var contributedPreviewPhotos: [CommunityPreviewPhoto] {
        zip(contributions, contributedOffsets).flatMap { contribution, offset in
            contribution.previewPhotos(startingAt: offset)
        }
    }

    /// Where each contribution starts in the merged gallery. Counted over the
    /// downloaded files and not ``CommunityPhotoContribution/photosOnRecord``,
    /// because the number is a position in what is shown.
    private var contributedOffsets: [Int] {
        var offset = photoFileURLs.count
        return contributions.map { contribution in
            defer { offset += contribution.photoFileURLs.count }
            return offset
        }
    }

    /// Every downloaded photograph, in the order the strip draws them. Unlike
    /// ``previewPhotos`` it drops nothing: when the pins and the files
    /// disagree, the pictures lose their places and stay.
    var galleryPhotos: [CommunityGalleryPhoto] {
        ownGalleryPhotos
            + zip(contributions, contributedOffsets).flatMap { contribution, offset in
                contribution.galleryPhotos(startingAt: offset)
            }
            + commonsGalleryPhotos
    }

    /// The hike author's own photographs, which is what the review screen draws
    /// (``ownPreviewPhotos``).
    var ownGalleryPhotos: [CommunityGalleryPhoto] { galleryPhotos(startingAt: 0) }

}
