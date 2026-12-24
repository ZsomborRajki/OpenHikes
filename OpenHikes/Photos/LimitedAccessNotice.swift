//
//  LimitedAccessNotice.swift
//  OpenHikes
//
//  What *Find Photos of This Hike* says and offers while the hiker shares only
//  some of their photo library.
//

import OpenHikesData
import SwiftUI

/// Under the review grid: that the search saw only the shared photos, and the
/// way to share more. Nothing under full access.
///
/// A view of its own, so the access level is not an input of the whole grid.
struct LimitedAccessNotice: View {
    let hike: Hike
    let controller: PhotoDiscoveryController

    private static let spacing: CGFloat = 12

    var body: some View {
        if controller.canSelectMorePhotos {
            VStack(spacing: Self.spacing) {
                Text("OpenHikes can only see the photos you’ve shared with it.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("photo-discovery-limited-access")

                // Not prominent: on the grid the call to action is Add.
                SelectMorePhotosButton(hike: hike, controller: controller)
                    .glassButtonStyle()
            }
        }
    }
}

/// *Select More Photos…*, with the anchor the system's picker is presented
/// from, so no screen can have the one without the other. The screen gives it
/// its button style.
struct SelectMorePhotosButton: View {
    let hike: Hike
    let controller: PhotoDiscoveryController

    @State private var presenter = LimitedLibraryPresenter()

    var body: some View {
        Button("Select More Photos\u{2026}") {
            Task { await controller.selectMorePhotos(in: hike, from: presenter) }
        }
        // At the regular size it is under a full tap target's height.
        .controlSize(.large)
        .accessibilityIdentifier("photo-discovery-select-more-button")
        .limitedLibraryAnchor(presenter)
    }
}
