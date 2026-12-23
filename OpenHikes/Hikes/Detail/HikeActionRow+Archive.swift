//
//  HikeActionRow+Archive.swift
//  OpenHikes
//
//  *Share Hike with Photos*, the second choice under *Share*.
//
//  Two choices rather than one, because a share sheet matches the *file*
//  against what each app declares it opens: a `.gpx` reaches every GPX reader
//  on the phone, and a `.zip` none of them. See ``HikeArchive`` for what is in
//  the archive.
//

import OpenHikesData
import SwiftUI

extension HikeActionRow {
    /// Offered only for a hike with photographs (see ``shareTile``): without
    /// them the archive is the `.gpx` in a worse container.
    ///
    /// The payload is a `Sendable` ``HikeArchive``, because the system calls
    /// the exporter off the main actor, where a `@Model` must not be read.
    /// Nothing is copied or zipped until a destination is picked.
    func archiveLink(_ route: [RouteCoordinate]) -> some View {
        ShareLink(
            item: HikeArchiveFile(archive: HikeArchive(
                hike: hike,
                route: route,
                places: hike.orderedPlaces(along: route, preparedBy: placeRows).map(\.place)
            )),
            preview: SharePreview(
                hike.displayTitle,
                icon: Image(systemName: "photo.on.rectangle.angled")
            )
        ) {
            Label(String(localized: "Share Hike with Photos"), systemImage: "square.and.arrow.up.on.square")
        }
    }
}
