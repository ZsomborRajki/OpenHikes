//
//  MapSheet+PhotoGallery.swift
//  OpenHikes
//
//  Opening the sheet's photographs full screen: see ``PhotoGallery``. Not a
//  destination, so the screen underneath stays on the stack, which is what
//  keeps a shared hike's downloaded files.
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

    /// One of a shared hike's photographs, over its preview.
    func openGallery(of listing: CommunityListing, photos: [CommunityGalleryPhoto], at index: Int) {
        guard let opening = photos.first(where: { $0.index == index }) else { return }
        // So a gallery opened before the last of a curated route's Commons
        // photographs landed pages on to them. Made once, as the gallery opens:
        // it leaves out what was taken down before that.
        let live = CommunityPhotoViewer.Live(
            session: presentation.communityPreview(of: listing),
            blockList: appModel.communityBlocks,
            review: appModel.communityReview
        )
        presentation.photoGallery.open(at: .file(opening.fileURL)) {
            CommunityPhotoViewer(
                photos: photos,
                startFile: opening.fileURL,
                mapController: mapController,
                listing: listing,
                onShowOnMap: presentation.makeRoomForTheMap,
                community: appModel.community,
                live: live,
                // Absent on a launch with no transport, so a menu is never drawn
                // over an action the launch could not perform.
                actions: appModel.communityTransport.map { transport in
                    CommunityPhotoViewer.Context(
                        listing: listing,
                        blockList: appModel.communityBlocks,
                        transport: transport,
                        // Whether this account may take a contribution down, and where
                        // a takedown is recorded so the trail behind stops drawing it.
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
