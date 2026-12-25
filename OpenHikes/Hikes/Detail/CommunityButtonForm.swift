//
//  CommunityButtonForm.swift
//  OpenHikes
//
//  The forms the community button opens, one at a time, and which of them
//  finishes sending photographs.
//

import Foundation
import OpenHikesData
import SwiftData

enum CommunityButtonForm: Hashable, Identifiable {
    case photos(CommunityPhotoTarget)
    case share
    case withdrawHike
    /// Names other records than ``withdrawHike`` does.
    case withdrawPhotos

    var id: Self { self }
}

extension CommunityButtonForm {
    /// The form that sent the photographs, which opens on finishing them.
    ///
    /// It needs a real target although finishing uses none: should the
    /// submission turn out to be gone, the form falls back to its strip and
    /// aims the next send at it.
    ///
    /// - Parameter savedTrail: The trail the hike was saved from, if it was.
    /// - Returns: `nil` for a hike with no listing of its own either, which was
    ///   sent as a retread: see ``finishingPhotos(ofRetread:in:)``.
    static func finishingPhotos(of hike: Hike, to savedTrail: CommunityPhotoTarget?) -> Self? {
        let target = savedTrail ?? .published(listingID: hike.communityListingID, title: hike.displayTitle)
        return target.map(Self.photos)
    }

    /// The same for a retread, whose target only ``CommunityPublishingCheck``
    /// can find. With none, the share form says why.
    static func finishingPhotos(ofRetread hike: Hike, in context: ModelContext) async -> Self {
        let eligibility = await CommunityPublishingCheck.eligibility(of: hike, in: context)
        return eligibility?.photoTarget.map(Self.photos) ?? .share
    }
}
