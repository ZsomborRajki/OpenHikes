//
//  MapSheet+CommonsPhotos.swift
//  OpenHikes
//
//  The two screens a Wikimedia Commons pin on the *Community* tab's map opens:
//  one photograph, and a group of them too close together to draw apart.
//

import SwiftUI

extension MapSheet {
    func commonsPhotoDestination(_ photo: CommonsPhoto, route: SheetRoute) -> some View {
        CommonsPhotoView(
            photo,
            among: appModel.community.areaPhotos,
            map: mapController,
            maker: trailMaker,
            claimsFirstFraming: { presentation.claimsFirstFraming(of: route) },
            onOpenGallery: { photos, opening in openGallery(of: photos, at: opening) }
        )
        // The closure above makes every copy a new view: see
        // `HikeDetailView+Equatable.swift`.
        .equatable()
    }

    func commonsPhotosDestination(_ photos: [CommonsPhoto], route: SheetRoute) -> some View {
        CommonsPhotoGroupView(
            photos,
            among: appModel.community.areaPhotos,
            map: mapController,
            claimsFirstFraming: { presentation.claimsFirstFraming(of: route) },
            // Over the grid, so Back comes back to the group.
            onOpen: { photo in presentation.path.append(.commonsPhoto(photo)) }
        )
        // As above.
        .equatable()
    }
}
