//
//  MapSheet+PhotoGallery.swift
//  OpenHikes
//
//  Opening the sheet's photographs full screen — see ``PhotoGallery``.
//
//  Not destinations: a photograph is opened over the screen it is on, and that
//  screen stays where it is on the stack. That is also what keeps a shared
//  hike's pictures alive under its gallery, since the files belong to the
//  visit underneath, which keeps them for as long as its route is on the
//  stack.
//

import OpenHikesData
import SwiftUI

extension MapSheet {
    /// One of a hike's photographs, with the rest of them to page through.
    func openGallery(of hike: Hike, at photoID: UUID) {
        presentation.photoGallery.open(at: .hike(photoID)) {
            HikePhotoViewer(
                hike: hike,
                startID: photoID,
                highlight: highlight,
                mapController: mapController,
                presentation: presentation,
                photoPins: photoPins
            )
        }
    }

    /// One of a shared hike's photographs, over the preview that downloaded
    /// them.
    func openGallery(of listing: CommunityListing, photos: [CommunityGalleryPhoto], at index: Int) {
        guard let opening = photos.first(where: { $0.index == index }) else { return }
        presentation.photoGallery.open(at: .file(opening.fileURL)) {
            CommunityPhotoViewer(
                photos: photos,
                startFile: opening.fileURL,
                mapController: mapController,
                listing: listing,
                onShowOnMap: presentation.makeRoomForTheMap,
                community: appModel.community,
                // The preview underneath, so a gallery opened before the last
                // of a curated route's Commons photographs landed pages on to
                // them.
                live: CommunityPhotoViewer.Live(
                    session: presentation.communityPreview(of: listing),
                    blockList: appModel.communityBlocks,
                    review: appModel.communityReview
                ),
                // Absent on a launch with no transport, which is every hosted
                // suite and every UI scenario that did not ask for one — the
                // rule the share button and the community list already follow,
                // so a menu is never drawn over an action the launch could not
                // perform.
                actions: appModel.communityTransport.map { transport in
                    CommunityPhotoViewer.Context(
                        listing: listing,
                        blockList: appModel.communityBlocks,
                        transport: transport,
                        // Whether this account may take a contribution down —
                        // a fact about the account rather than about the
                        // photograph — and where a takedown is recorded so the
                        // trail behind this gallery stops drawing it. See
                        // ``CommunityReviewQueue``.
                        review: appModel.communityReview
                    )
                }
            )
        }
    }

    /// Wikimedia Commons photographs the *Community* tab found.
    func openGallery(of photos: [CommonsPhoto], at opening: CommonsPhoto) {
        presentation.photoGallery.open(at: .file(opening.fileURL)) {
            CommonsPhotoGallery(
                photos: photos,
                opening: opening,
                mapController: mapController,
                onShowOnMap: presentation.makeRoomForTheMap
            )
        }
    }
}
