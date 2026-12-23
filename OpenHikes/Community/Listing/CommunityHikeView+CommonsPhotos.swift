//
//  CommunityHikeView+CommonsPhotos.swift
//  OpenHikes
//
//  What Wikimedia Commons has along a curated route: the preview's third fetch,
//  on the terms of the contributions' one. The photographs are credited where
//  they are shown, because the license each came under is the only reason the
//  app may show it.
//
//  The answer takes ten or twenty seconds on a slow connection, so the page
//  says it is looking. See ``CommonsPhotoArrivals``.
//

import OpenHikesData
import os
import SwiftUI

extension CommunityHikeView {
    /// Asks Commons for the photographs taken along `route`, and hangs them on
    /// the detail already on screen as they land. Only for a route from
    /// OpenStreetMap.
    ///
    /// **A failure is silent**: the spinner, the caption and any placeholders
    /// go.
    func loadCommonsPhotos(along route: [RouteCoordinate]) {
        guard listing.isCurated else { return }
        // Before the task, so that the spinner is up in the same pass as the
        // page.
        session.commonsArrivals = CommonsPhotoArrivals()
        session.commonsTask = Task {
            // On every way out: a spinner left behind would say photographs are
            // still coming.
            defer {
                if session.commonsArrivals != nil {
                    withAnimation { session.commonsArrivals = nil }
                }
            }
            let photos: [CommonsPhoto]
            do {
                photos = try await transport.commonsPhotos(
                    for: listing,
                    along: route,
                    downloadingInto: session.downloadDirectory
                ) { @MainActor progress in
                    receive(progress)
                }
            } catch {
                Self.fetchLogger.debug(
                    "Could not load Commons photos: \(error.publicLogText, privacy: .public)"
                )
                return
            }
            guard !Task.isCancelled, !photos.isEmpty else { return }
            // The detail on screen now: a retry replaces `phase`, and the
            // contributions may have landed on it.
            guard case .loaded(var detail) = session.phase else { return }
            // The source has usually reported every one of them already. One
            // that reports nothing lands them all here.
            if detail.commonsPhotos != photos {
                detail.commonsPhotos = photos
                withAnimation { session.phase = .loaded(detail) }
            }
            // The whole merged set. See ``publishPhotoPins(_:)``.
            publishPhotoPins(visible(detail))
        }
    }

    /// One report from the Commons question. Nothing for a visit that has
    /// ended, whose map belongs to whatever replaced it.
    func receive(_ progress: CommonsRouteProgress) {
        guard !Task.isCancelled else { return }
        let joined = withAnimation { session.record(progress) }
        guard let joined else { return }
        // The strip only grows at its end, so the map adds pins and leaves the
        // others standing. See
        // ``MapView/Coordinator/applyCommunityPhotoPins(_:on:)``.
        publishPhotoPins(visible(joined))
    }

    /// The strip's heading, with a small spinner beside it while Commons is
    /// still being asked. The heading says so as its value, and the spinner is
    /// hidden: on its own it would not say what is in progress.
    func photoStripHeading(isLoading: Bool) -> some View {
        HStack(spacing: 8) {
            Text("Photos")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(isLoading ? String(localized: "Loading") : "")
                .accessibilityIdentifier("community-photos-heading")
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the strip says before it knows how many photographs are coming,
    /// which can still be none.
    var commonsSearchCaption: some View {
        Text("Looking for photos along the trail…")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("community-commons-searching")
    }

    /// Whose photographs these are, under the strip that shows them. One
    /// sentence for the set: each picture's own credit is on its page in the
    /// gallery.
    @ViewBuilder
    func commonsAttribution(_ detail: CommunityHikeDetail) -> some View {
        if !detail.commonsPhotos.isEmpty {
            Text("Photos from Wikimedia Commons, each under its own license. Open one to see who took it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("community-commons-attribution")
        }
    }
}
