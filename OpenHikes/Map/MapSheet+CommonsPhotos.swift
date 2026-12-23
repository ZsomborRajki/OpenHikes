//
//  MapSheet+CommonsPhotos.swift
//  OpenHikes
//
//  The two screens a Wikimedia Commons pin on the *Community* tab's map opens:
//  one photograph, and a group of them too close together to draw apart.
//

import SwiftUI

extension MapSheet {
    /// The photograph or the group `route` is about.
    @ViewBuilder
    func commonsDestination(for route: SheetRoute, among found: CommunityCommonsPhotos) -> some View {
        switch route {
        case let .commonsPhoto(photo):
            CommonsPhotoView(
                photo,
                among: found,
                map: mapController,
                maker: trailMaker,
                claimsFirstFraming: { presentation.claimsFirstFraming(of: route) },
                onOpenGallery: { photos, opening in openGallery(of: photos, at: opening) }
            )
            // The closure above makes every copy a new view: see
            // `HikeDetailView+Equatable.swift`.
            .equatable()
        case let .commonsPhotos(photos):
            CommonsPhotoGroupView(
                photos,
                among: found,
                map: mapController,
                claimsFirstFraming: { presentation.claimsFirstFraming(of: route) },
                // Over the grid, so Back comes back to the group.
                onOpen: { photo in presentation.path.append(.commonsPhoto(photo)) }
            )
            // As above.
            .equatable()
        case .communityHike, .hike, .newPlace, .pendingPhotos, .pendingSubmission, .place, .offlineCountries,
            .placesAround, .placesNearby, .recording, .routeEdit, .routeStyle, .totals, .trailDraft, .walk:
            EmptyView()
        }
    }
}
