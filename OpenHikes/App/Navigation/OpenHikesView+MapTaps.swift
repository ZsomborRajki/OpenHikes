//
//  OpenHikesView+MapTaps.swift
//  OpenHikes
//
//  Where a tap on something MapKit drew ends up. A pin and a line open a push
//  into a navigation stack the map cannot see, so this view, which owns the
//  stack and is never taken down, claims both once and the map calls back.
//
//  Not inline in `onAppear`, whose closure is inlined into the body that
//  declares it: reading `selectedHike` there would cost the whole map screen a
//  render.
//

import OpenHikesData
import SwiftUI

extension OpenHikesView {
    /// Points the map's pins and lines at the sheet's navigation stack. Called
    /// once, from the map's `onAppear`.
    ///
    /// What these closures reach is **captured rather than read off `self`**,
    /// because they outlive every copy of this struct.
    func claimMapTaps(mapControls: MapControlModals) {
        appModel.community.onOpenListing { [sheet, selection = $selectedHike, context = modelContext] listing in
            sheet.open(
                listing,
                // A pin has no list in front of it to derive this from.
                importedAs: try? CommunityImport.existingImport(of: listing.id, in: context),
                selectedHike: &selection.wrappedValue
            )
        }
        appModel.community.onOpenCommonsPhoto { [sheet] photo in
            sheet.showCommonsPhoto(photo)
        }
        appModel.community.onOpenCommonsPhotos { [sheet] photos in
            sheet.showCommonsPhotos(photos)
        }
        // The picture in a photo pin's callout flies into the gallery it
        // opens.
        appModel.community.gallerySources = sheet.photoGallery.sources
        // Read when the tap arrives: a captured hike would be the one selected
        // when the map first appeared, which is usually none.
        drawnRouteTap.onOpen { [sheet, selection = $selectedHike] in
            guard let hike = selection.wrappedValue else { return }
            sheet.showDrawnRoute(hike)
        }
        // *Map Modes* opens it over the map once it has gone: see
        // ``MapControlModals/mapModesDidDismiss()``.
        mapControls.onOpenOfflineMaps { [sheet] in
            sheet.showOfflineCountries()
        }
    }
}
