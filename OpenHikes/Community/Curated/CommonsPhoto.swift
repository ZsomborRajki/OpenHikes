//
//  CommonsPhoto.swift
//  OpenHikes
//
//  A photograph from Wikimedia Commons: along a curated route, which has none
//  of its own (zero `image` tags on 106 hiking relations), along a hike in the
//  library that has none, or in an area the *Community* tab or the trail maker
//  searched. ``CommonsPhotoQuery`` is what is asked, and ``CommonsTrailPhotos``
//  and ``CommonsAreaPhotos`` which of the answers are kept.
//
//  On a curated route it goes after everything people published, in one gallery
//  numbered as ``CommunityHikeDetail/galleryPhotos`` numbers the rest, so that
//  a pin, a tile and a page agree about which picture is which.
//

import CoreLocation
import Foundation
import OpenHikesData

/// One Wikimedia Commons photograph, downloaded.
nonisolated struct CommonsPhoto: Hashable, Sendable {
    /// Where the camera stood, snapped onto the route when one was asked about,
    /// and when the picture was taken.
    var pin: CommunityPhotoPin
    /// The downloaded copy, in a directory whoever asked for it owns and
    /// deletes.
    var fileURL: URL
    var credit: CommonsPhotoCredit
    /// Where the copy at ``fileURL`` was downloaded from, so that one deleted
    /// with its directory can be fetched again. `nil` for the seeded ones.
    var thumbnailURL: URL?
}

/// Who took a Commons photograph, and what they shared it under. Carried onto
/// every gallery page and saved copy, because the license is the only reason
/// the app may show the picture.
nonisolated struct CommonsPhotoCredit: Codable, Hashable, Sendable {
    /// The author as the file page names them, or `nil` when it names nobody,
    /// and the source page is then the whole of the credit.
    var author: String?
    var license: HikePhotoLicense

    /// `licence` on the wire, the key ``CommonsPhotoStore`` and published
    /// community payloads were first written with.
    private enum CodingKeys: String, CodingKey {
        case author = "author"
        case license = "licence" // swiftlint:disable:this american_spelling_in_copy
    }
}

// MARK: - In the merged gallery

nonisolated extension CommunityHikeDetail {
    /// Where the Commons photographs start in the merged gallery: after the
    /// hike's own and after every contributed set. Counted over the
    /// **downloaded** files, because the index is a position among what
    /// arrived.
    var commonsOffset: Int {
        contributions.reduce(photoFileURLs.count) { total, contribution in
            total + contribution.photoFileURLs.count
        }
    }

    /// The Commons photographs, for the map.
    var commonsPreviewPhotos: [CommunityPreviewPhoto] {
        let offset = commonsOffset
        return commonsPhotos.enumerated().compactMap { index, photo in
            guard let coordinate = photo.pin.coordinate else { return nil }
            return CommunityPreviewPhoto(
                index: offset + index,
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                capturedAt: photo.pin.capturedAt,
                fileURL: photo.fileURL
            )
        }
    }

    /// The Commons photographs, for the strip and the gallery, each carrying
    /// its credit and license.
    var commonsGalleryPhotos: [CommunityGalleryPhoto] {
        let offset = commonsOffset
        return commonsPhotos.enumerated().map { index, photo in
            CommunityGalleryPhoto(
                index: offset + index,
                pin: photo.pin,
                fileURL: photo.fileURL,
                contribution: nil,
                commons: photo.credit
            )
        }
    }
}
