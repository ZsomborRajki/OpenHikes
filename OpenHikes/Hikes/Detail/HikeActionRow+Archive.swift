//
//  HikeActionRow+Archive.swift
//  OpenHikes
//
//  The second choice under *Share* on the hike detail screen: the one that
//  sends the pictures too.
//
//  The subject is why there are two choices rather than one clever one. A
//  share sheet fills its "Copy to <App>" row by matching the *file* against
//  what each installed app declares it opens, so a `.gpx` reaches every GPX
//  reader on the phone and a `.zip` reaches none of them. The hiker sending a
//  route to their mapping app and the hiker getting their photographs out of
//  a single-copy store want different files, and a button that silently
//  switched from the first to the second the day they took a picture would
//  take a working destination away without saying so. See ``HikeArchive`` for
//  what is in the archive and why the originals travel.
//
//  It was a row at the foot of the card, under *Statistics* and the map's
//  settings, where a hiker who had just tapped *Share* at the top and got a
//  bare route had no reason to look. The two are one menu now, each still
//  named for what it sends.
//

import OpenHikesData
import SwiftUI

extension HikeActionRow {
    /// Hands the route *and its photographs* to the share sheet as a `.zip`.
    ///
    /// Offered only for a hike that has photographs — see ``shareTile`` —
    /// because for one that does not the archive is the `.gpx` with a folder
    /// around it: a second choice offering the same bytes in a worse
    /// container.
    ///
    /// The payload is a `Sendable` ``HikeArchive`` snapshot for the reason
    /// the route's own link is: `ShareLink` passes the exporter to the
    /// system, which calls it off the main actor, where a `@Model` must not be
    /// read. Nothing is copied or zipped until a destination is picked. The
    /// line in it is the one the hike's screen read off the main actor — see
    /// ``ShownLine``.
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
