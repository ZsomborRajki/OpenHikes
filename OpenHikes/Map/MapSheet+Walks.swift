//
//  MapSheet+Walks.swift
//  OpenHikes
//
//  A walk's summary, pushed onto the sheet — see ``WalkSummaryView``.
//
//  Its own file for the reason ``MapSheetHikes`` is one: the sheet's own file
//  is at the length the linter allows, and this is a destination rather than
//  more of the sheet.
//

import OpenHikesData
import SwiftUI

extension MapSheet {
    /// The summary, with the share card it presents kept by the presentation
    /// rather than by the summary, so a rotation does not close it — see
    /// ``WalkShareSession``.
    ///
    /// A walk whose hike has gone has no line, as ever: a ``ShownLine`` nothing
    /// shows lands nothing.
    func walkDestination(_ walk: HikeWalk, route: SheetRoute) -> some View {
        let hike = walk.hike
        let line = hike.map { presentation.hikeInteraction(for: $0).line } ?? ShownLine()
        return WalkSummaryView(
            walk: walk,
            line: line,
            walkHighlight: walkHighlight,
            mapController: mapController,
            share: presentation.walkShare(for: route),
            onShowOnMap: presentation.makeRoomForTheMap
        )
        .showing(line, of: hike, in: appModel)
    }

    /// A walk tapped in the library's history: its summary, over the list
    /// and not over its trail's screen, so *Back* is the history again.
    ///
    /// The trail is selected first, as a hike's row selects it, so the map
    /// draws the line *Show on Map* lays the walk's stretches over. A walk
    /// whose trail the library does not hold selects nothing, and its
    /// summary has no line to show, as ``walkDestination(_:route:)`` says.
    func openWalk(_ walk: HikeWalk, along hike: Hike?) {
        if let hike { selectedHike = hike }
        presentation.path = [.walk(walk)]
    }
}
