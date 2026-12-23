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
            health: routeEditHealth,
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

    /// What an edit needs to replace a hike's workout, on a launch that has
    /// Health at all — see ``RouteEditWorkout``.
    private var routeEditHealth: RouteEditWorkout.Health? {
        let recorder = appModel.hikeRecorder
        return recorder.workoutWriter.map { writer in
            RouteEditWorkout.Health(
                writer: writer,
                queue: recorder.workoutQueue,
                container: appModel.container,
                defaults: appModel.defaults,
                weatherState: recorder.weatherState
            )
        }
    }
}
