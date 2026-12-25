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
    let line: ShownLine

    var body: some View {
        NavigationLink(value: SheetRoute.routeEdit(hike)) {
            PlaceCardActionLabel(title: String(localized: "Edit Route"), systemImage: "scribble.variable")
        }
        .buttonStyle(.plain)
        // Nothing is saved over a line that is owed.
        .disabled(line.isOwed)
        .accessibilityIdentifier("hike-edit-route")
    }
}
