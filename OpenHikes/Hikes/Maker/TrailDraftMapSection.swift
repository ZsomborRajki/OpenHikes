//
//  TrailDraftMapSection.swift
//  OpenHikes
//
//  The maker's *On the Map* section: what changes how the map behind the
//  sheet draws, and not what the trail is.
//
//  **Color By** is Route Style's control, bound to the setting every hike
//  shares (``RouteShading``). It is shown for a hiking line that has had
//  colors to show, and then stays (``TrailDraftShading``). *Hiking Routes* is
//  chosen on *Map Modes* alone (``HikingRoutesPicker``).
//
//  Its own `View`, so that what it reads stays out of ``TrailDraftView``'s
//  body.
//

import OpenHikesData
import SwiftUI

struct TrailDraftMapSection: View {
    let maker: TrailDraftController

    var body: some View {
        if maker.draft.travelMode == .hiking, !maker.shading.offered.isEmpty {
            Section {
                RouteColoringPicker()
                    .accessibilityIdentifier("trail-draft-coloring")
            } header: {
                Text("On the Map")
            }
        }
    }
}
