//
//  MapSheet+RouteEdit.swift
//  OpenHikes
//
//  *Edit Route*, pushed onto the sheet: see ``RouteTrimView``.
//

import OpenHikesData
import SwiftUI

extension MapSheet {
    /// *Edit Route*. Its cuts are kept by the presentation, so a rotation keeps
    /// them.
    func routeEditDestination(of hike: Hike, route: SheetRoute) -> some View {
        let line = presentation.hikeInteraction(for: hike).line
        return RouteTrimView(
            hike: hike,
            line: line,
            session: presentation.session(for: route) { RouteTrimSession() },
            preview: appModel.routeTrim,
            health: HikeWorkoutAccess(
                recorder: appModel.hikeRecorder,
                container: appModel.container,
                defaults: appModel.defaults
            ),
            routing: RouteReroute.Services(
                router: appModel.trailMaker.hikingRouter,
                graph: appModel.trailGraphProvider
            ),
            onFirstAppear: {
                // Once a visit: a turn of the phone appears the screen again,
                // and must not take the camera off where the hiker has it.
                guard presentation.claimsFirstFraming(of: route) else { return }
                presentation.makeRoomForTheMap()
                mapController.fitToRoute()
            },
            onShowStretch: { stretch in
                presentation.makeRoomForTheMap()
                mapController.showDrawnLine(stretch)
            },
            onDone: {
                guard presentation.path.last == route else { return }
                presentation.path.removeLast()
            }
        )
        .showing(line, of: hike, in: appModel)
    }
}
