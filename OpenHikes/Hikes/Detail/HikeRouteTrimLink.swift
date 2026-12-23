//
//  HikeRouteTrimLink.swift
//  OpenHikes
//
//  *Edit Route* on a hike's screen: see ``RouteTrimView``. The same row on
//  every hike, because a drawn trail keeps nothing of how it was drawn
//  (``TrailDraftSave``) and is edited like any other line.
//

import OpenHikesData
import SwiftUI

struct HikeRouteTrimLink: View {
    let hike: Hike

    var body: some View {
        NavigationLink(value: SheetRoute.routeEdit(hike)) {
            PlaceCardActionLabel(title: String(localized: "Edit Route"), systemImage: "scribble.variable")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hike-edit-route")
    }
}
