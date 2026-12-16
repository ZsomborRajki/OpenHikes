//
//  CommonsPhotoGallery.swift
//  OpenHikes
//
//  Wikimedia Commons photographs, full screen, in the gallery a curated
//  route's preview uses — with its credit, its paging and its *Show on Map*.
//
//  Opened from the picture at the head of a photograph's screen on the
//  *Community* tab, and from the one at the head of the trail maker's place
//  card — see ``TrailPlacePhotoHeader``.
//

import SwiftUI

struct CommonsPhotoGallery: View {
    let photos: [CommonsPhoto]
    /// The one tapped. Only the opening page.
    let opening: CommonsPhoto
    let mapController: MapController
    /// Told as *Show on Map* is pressed, so whatever is under the gallery gets
    /// out of the way of the spot too.
    var onShowOnMap: () -> Void = { /* no-op default */ }

    var body: some View {
        CommunityPhotoViewer(
            photos: photos.enumerated().map { index, photo in
                CommunityGalleryPhoto(
                    index: index,
                    pin: photo.pin,
                    fileURL: photo.fileURL,
                    contribution: nil,
                    commons: photo.credit
                )
            },
            startFile: opening.fileURL,
            mapController: mapController,
            onShowOnMap: onShowOnMap
        )
    }
}
