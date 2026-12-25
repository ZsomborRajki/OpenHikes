//
//  HikePhoto.swift
//  OpenHikesData
//
//  A photo attached to a hike, stored inline by SwiftData as part of
//  ``Hike/photos``.
//
//  Only the metadata lives here. The pixels are files the app keeps under
//  ``HikePhoto/fileName``, because a SwiftData column is loaded whole whenever
//  the row is touched.
//

import CoreLocation
import Foundation

/// What placed a photo on the trail, when the app did not watch it being taken.
///
/// `nil` is a photo pinned where the app itself knew the hiker to be. A value
/// means the photo came out of the system photo library, found by a search or
/// handed over by the picker, and is stored so a screen can say how sure the
/// pin is.
nonisolated public enum PhotoMatchEvidence: String, Codable, Hashable, Sendable {
    /// The asset's own recorded position, snapped onto the route. Used when no
    /// fix is close enough in time to place the photo by clock.
    case place = "place"
    /// The moment the photo was taken, against the route's own timestamps. The
    /// asset carried no position of its own.
    case time = "time"
    /// Both, and they agreed: the strongest of the four.
    case timeAndPlace = "timeAndPlace"
    /// The clock of a walk along this trail, evenly paced from its first match
    /// to its last: the weakest of the four, and the only one for an imported
    /// route, whose points carry somebody else's timestamps or none.
    case walk = "walk"
}

/// One photo attached to a hike.
///
/// A hike's photos decode as one array, so every property added after the first
/// release is optional. A missing key for one that is not throws, and that
/// loses every photo on the hike. A new key also needs its ``CodingKeys`` case.
nonisolated public struct HikePhoto: Codable, Hashable, Identifiable, Sendable {
    /// Stable identity, and the stem of the file the pixels are stored under.
    public var id: UUID
    /// When the picture was taken. For a picked photo that is read from the
    /// EXIF in its own bytes, because a `PHAsset` would need access to the
    /// whole library, and is the moment of import where there is none.
    public var capturedAt: Date
    /// The stored file's extension, taken from the bytes by
    /// ``ImageDataFormat/detect(in:)``, so an import's original bytes are
    /// written through untouched. A `String`, because it is persisted and an
    /// extension is stable across OS releases.
    public var pathExtension: String
    /// Where on the trail this photo belongs, or `nil` for one that could not
    /// be placed.
    public var latitude: Double?
    public var longitude: Double?

    /// The `PHAsset` this photo was copied out of, or for a capture mirrored to
    /// the library, the copy the mirror made — see
    /// ``Hike/linkPhoto(id:toAsset:)``.
    ///
    /// It keeps the same picture from being attached to one hike twice,
    /// whichever surface offers it. The capture time could not: two frames of a
    /// burst share a second. A picked photo gets it from
    /// `PhotosPickerItem/itemIdentifier`, which costs no photo-library
    /// permission.
    public var assetLocalIdentifier: String?

    /// How this photo came to be pinned where it is. See
    /// ``PhotoMatchEvidence``.
    public var matchEvidence: PhotoMatchEvidence?

    /// The community listing this photograph was copied out of, or `nil` for
    /// one the hiker took or imported. **A photograph this hiker did not take
    /// must never be published under their name**, and a hike saved from a
    /// listing can be contributed to. Read through ``isOwn``.
    public var importedFromListingID: String?

    /// Who took this photograph, for one contributed to a shared trail or
    /// copied from Wikimedia Commons, where ``license`` says what it is shared
    /// under.
    ///
    /// `nil` for the hiker's own, for one off the hike author's own submission,
    /// whose credit is ``Hike/importedAuthorName``, and for a contributor who
    /// asked for no credit. Never evidence that a photo is the hiker's own:
    /// that is ``isOwn``'s question.
    public var importedAuthorName: String?

    /// The date of the upload this picture counts as sent by, with its hike or
    /// as a contribution: the first that holds it and is not known to be gone.
    /// `nil` for one to be offered. The share form leaves a sent one out: a
    /// second send adds a copy and never replaces the first.
    ///
    /// *Sent*, not *published*: a reviewer may still say no. Set by
    /// `CommunityPublisher.markSent(_:by:as:on:at:)` for the files that really left
    /// this device, and taken back by `CommunityPublisher.unmarkSent(by:on:)`.
    public var sentToCommunityAt: Date?

    /// The photo submissions this picture went with, oldest first, or `nil` for
    /// one that went with none, or before this was kept. A hike's own columns
    /// name its last set alone, and a removal request has to name them all
    /// (``Hike/contributedPhotoSubmissions``).
    ///
    /// Written and struck off with ``sentToCommunityAt``. The names are for a
    /// reviewer, so nothing that leaves the hiker's devices may carry them.
    public var contributedInSubmissions: [String]? // swiftlint:disable:this discouraged_optional_collection

    /// `true` for a row that says where a photo was taken and never had the
    /// photo: a `<wpt>` in an imported GPX file. Told apart so the app does not
    /// send the hiker to look for it on another device. Read through
    /// ``recordsPlaceOnly``.
    public var isPlaceOnly: Bool? // swiftlint:disable:this discouraged_optional_boolean

    /// The place on the trail this is a photograph *of*, or `nil` for one of
    /// the walk as a whole. It only says which photos a place's card shows;
    /// they stay the hike's in every other way.
    ///
    /// Cleared by ``Hike/removePlace(id:in:)``. A place deleted on another
    /// device leaves a link to nothing here, which reads as no place.
    public var placeID: UUID?

    /// The open license this photograph was copied under, for a copy from
    /// Wikimedia Commons. The author is ``importedAuthorName``, and
    /// ``HikePhotoLicense`` has what the license asks of anybody showing the
    /// picture.
    public var license: HikePhotoLicense?

    /// The keys the `CD_photos` blob is written with, spelled out only so
    /// ``license`` keeps the `licence` key it was first saved under. With a
    /// synthesized key every copy already saved would decode without its
    /// license, which ``isOwn`` reads as the hiker's own to publish.
    ///
    /// A property left out here still compiles, and an optional one is then
    /// never written, so `HikePhotoLicenseTests` holds every stored property to
    /// appearing in the blob.
    private enum CodingKeys: String, CodingKey {
        case assetLocalIdentifier = "assetLocalIdentifier"
        case capturedAt = "capturedAt"
        case contributedInSubmissions = "contributedInSubmissions"
        case id = "id"
        case importedAuthorName = "importedAuthorName"
        case importedFromListingID = "importedFromListingID"
        case isPlaceOnly = "isPlaceOnly"
        case latitude = "latitude"
        case license = "licence" // swiftlint:disable:this american_spelling_in_copy
        case longitude = "longitude"
        case matchEvidence = "matchEvidence"
        case pathExtension = "pathExtension"
        case placeID = "placeID"
        case sentToCommunityAt = "sentToCommunityAt"
    }

    public init(
        id: UUID = UUID(),
        capturedAt: Date = .now,
        pathExtension: String = ImageDataFormat.jpeg.pathExtension,
        coordinate: CLLocationCoordinate2D? = nil,
        assetLocalIdentifier: String? = nil,
        matchEvidence: PhotoMatchEvidence? = nil,
        importedFromListingID: String? = nil,
        importedAuthorName: String? = nil,
        isPlaceOnly: Bool? = nil, // swiftlint:disable:this discouraged_optional_boolean
        license: HikePhotoLicense? = nil
    ) {
        self.id = id
        self.capturedAt = capturedAt
        self.pathExtension = pathExtension
        latitude = coordinate?.latitude
        longitude = coordinate?.longitude
        self.assetLocalIdentifier = assetLocalIdentifier
        self.matchEvidence = matchEvidence
        self.importedFromListingID = importedFromListingID ?? license.map(Self.legacyOwnershipStamp)
        self.importedAuthorName = importedAuthorName
        self.isPlaceOnly = isPlaceOnly
        self.license = license
    }

    /// The listing stamp a licensed copy carries so a build that predates
    /// ``license`` still reads it as somebody else's. Such a build answers
    /// ``isOwn`` from ``importedFromListingID`` alone, and would offer the
    /// photograph for publishing with no credit.
    ///
    /// It names the Commons page, and nothing reads it as a listing.
    static func legacyOwnershipStamp(for license: HikePhotoLicense) -> String {
        "commons:\(license.sourceURL.absoluteString)"
    }

    /// Whether this photograph is the hiker's own to publish, the question
    /// every community path asks. ``license`` answers it on its own;
    /// ``legacyOwnershipStamp(for:)`` is for older builds only.
    public var isOwn: Bool { importedFromListingID == nil && license == nil }

    /// Whether this row is a place on the trail rather than a picture.
    public var recordsPlaceOnly: Bool { isPlaceOnly == true }

    /// Where a photograph came from, as against where it sits on the trail: the
    /// fields the surface that produced it fills in, and that storing it does
    /// not work out for itself.
    public struct Origin: Sendable {
        public var assetLocalIdentifier: String?
        public var matchEvidence: PhotoMatchEvidence?
        public var importedFromListingID: String?
        public var importedAuthorName: String?
        public var license: HikePhotoLicense?

        /// A photograph the app watched being taken.
        public static var own: Self { Self() }

        public init(
            assetLocalIdentifier: String? = nil,
            matchEvidence: PhotoMatchEvidence? = nil,
            importedFromListingID: String? = nil,
            importedAuthorName: String? = nil,
            license: HikePhotoLicense? = nil
        ) {
            self.assetLocalIdentifier = assetLocalIdentifier
            self.matchEvidence = matchEvidence
            self.importedFromListingID = importedFromListingID
            self.importedAuthorName = importedAuthorName
            self.license = license
        }
    }

    /// The trail position this photo was anchored to, if any.
    public var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Whether this photo can point at a place on the map.
    public var isAnchored: Bool { coordinate != nil }

    /// Whether a copy of this picture is already in the public database,
    /// approved or not.
    public var hasBeenSentToCommunity: Bool { sentToCommunityAt != nil }

    /// The file the pixels are stored under, relative to the photo directory.
    public var fileName: String { "\(id.uuidString).\(pathExtension)" }

    /// The file the gallery thumbnail is stored under. Always JPEG, whatever
    /// the original was: it can be made again.
    public var thumbnailFileName: String {
        "\(id.uuidString).\(ImageDataFormat.jpeg.pathExtension)"
    }
}

public extension Hike {
    /// This hike's photos, oldest first: the order the strip and the viewer
    /// page through. Sorted on every read, so read it once per pass.
    var orderedPhotos: [HikePhoto] {
        photos.inGalleryOrder()
    }

    var hasPhotos: Bool { !photos.isEmpty }
}

nonisolated public extension Sequence<HikePhoto> {
    /// These photos in the order of ``Hike/orderedPhotos``.
    func inGalleryOrder() -> [HikePhoto] {
        sorted { lhs, rhs in
            // The identifiers are compared only on a tie, because `uuidString`
            // allocates a string.
            if lhs.capturedAt != rhs.capturedAt { return lhs.capturedAt < rhs.capturedAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}

public extension Hike {
    /// Appends a photo whose pixels are already on disk.
    func addPhoto(_ photo: HikePhoto) {
        guard !photos.contains(where: { $0.id == photo.id }) else { return }
        photos.append(photo)
    }

    /// The photographs filed under one place, in gallery order. Picked out
    /// before they are sorted, because a place holds few of them.
    func photos(ofPlace placeID: UUID) -> [HikePhoto] {
        photos.filter { $0.placeID == placeID }.inGalleryOrder()
    }

    /// Files one photograph under a place, answering it as filed.
    @discardableResult func filePhoto(id: UUID, underPlace placeID: UUID?) -> HikePhoto? {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return nil }
        guard photos[index].placeID != placeID else { return photos[index] }
        photos[index].placeID = placeID
        return photos[index]
    }

    /// Records the library asset the mirror copied this photograph to,
    /// answering it as linked, or `nil` when it is no longer here. A photograph
    /// that already names an asset keeps it: that is the one it came from, and
    /// the one a later scan finds.
    @discardableResult func linkPhoto(id: UUID, toAsset localIdentifier: String) -> HikePhoto? {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return nil }
        guard photos[index].assetLocalIdentifier == nil else { return photos[index] }
        photos[index].assetLocalIdentifier = localIdentifier
        return photos[index]
    }

    /// Returns every photograph filed under a place to the hike's own gallery.
    func unfilePhotos(fromPlace placeID: UUID) {
        guard photos.contains(where: { $0.placeID == placeID }) else { return }
        // One assignment, because every element write to a `@Model` array
        // property is a separate change notification.
        photos = photos.map { photo in
            guard photo.placeID == placeID else { return photo }
            var unfiled = photo
            unfiled.placeID = nil
            return unfiled
        }
    }

    /// Forgets a photo. The caller removes the file, which is off-main work.
    @discardableResult func removePhoto(id: UUID) -> HikePhoto? {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return nil }
        return photos.remove(at: index)
    }
}
