//
//  MapSheet+Walks.swift
//  OpenHikes
//
//  A walk's summary, pushed onto the sheet: see ``WalkSummaryView``.
//

import OpenHikesData
import SwiftUI

extension MapSheet {
    /// The summary, with its share card's state kept by the presentation, so a
    /// rotation does not close it. A walk whose hike has gone has no line and no
    /// photographs.
    func walkDestination(_ walk: HikeWalk, route: SheetRoute) -> some View {
        let hike = walk.hike
        let interaction = hike.map { presentation.hikeInteraction(for: $0) }
        let line = interaction?.line ?? ShownLine()
        return WalkSummaryView(
            walk: walk,
            line: line,
            walkHighlight: walkHighlight,
            highlight: highlight,
            mapController: mapController,
            share: presentation.session(for: route) { WalkShareSession() },
            photos: walkPhotos(of: hike, interaction: interaction, route: route),
            onShowOnMap: presentation.makeRoomForTheMap
        )
        .showing(line, of: hike, in: appModel)
    }

    /// A walk tapped in the library's history: its summary, over the list, so
    /// *Back* is the history again. Its trail is selected first, so the map draws
    /// the line *Show on Map* lays the walk's stretches over.
    func openWalk(_ walk: HikeWalk, along hike: Hike?) {
        if let hike { selectedHike = hike }
        presentation.path = [.walk(walk)]
    }

    /// What the summary shows the hike's photographs with. The search of the
    /// library is the summary's own and not the hike's: the hike's screen can be
    /// under this one with a sheet of its own on the hike's flag, and one flag
    /// would have two screens present for it.
    private func walkPhotos(
        of hike: Hike?,
        interaction: HikeDetailInteraction?,
        route: SheetRoute
    ) -> WalkSummaryPhotos? {
        guard let hike, let interaction else { return nil }
        return WalkSummaryPhotos(
            discovery: presentation.session(for: route) { PhotoDiscoverySession() },
            commons: interaction.commonsPhotos,
            settings: appModel.storedSettings,
            pins: photoPins,
            onOpen: { photo in openGallery(of: hike, at: photo.id) }
        )
    }
}
