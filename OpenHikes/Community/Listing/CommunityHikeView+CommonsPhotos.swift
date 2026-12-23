//
//  CommunityHikeView+CommonsPhotos.swift
//  OpenHikes
//
//  The third fetch a curated route's preview makes: what Wikimedia Commons
//  has along it.
//
//  Split from `CommunityHikeView.swift` for length, the way the contributions
//  fetch is, which is why it is `internal` rather than `private`. Its three
//  decisions are the contributions fetch's three, for the same reasons — a
//  failure draws nothing, the answer goes with the visit, and nothing waits
//  for it but the import — and two more of its own. The photographs are
//  credited where they are shown, because the licence they came under is the
//  only reason the app may show them. See ``CommonsPhoto``.
//
//  And the page says they are coming. The question takes ten or twenty
//  seconds on a slow connection, and for all of that time the page used to
//  say nothing: no strip, no pins, nothing to tell a hiker there might be
//  pictures worth waiting for. So the strip's heading carries a spinner while
//  Commons is asked, as a list in Settings does while it is still filling.
//  The strip says it is looking, then holds a still placeholder for each
//  photograph once it knows how many are coming, and each photograph takes
//  its place, and its pin on the map, as it lands. Nothing pulses and nothing
//  counts stretches. When nothing comes, the section fades away, which keeps
//  the rule a failure is held to. See ``CommonsPhotoArrivals``.
//

import OpenHikesData
import os
import SwiftUI

extension CommunityHikeView {
    /// Where a failed Commons fetch goes instead of onto the screen.
    static var commonsLogger: Logger {
        Logger(subsystem: "OpenHikes", category: "Community")
    }

    /// Asks Commons for the photographs taken along `route`, and hangs them on
    /// the detail already on screen as they land.
    ///
    /// Only for a route from OpenStreetMap; a published hike carries the
    /// photographs its author took, and the transport answers it with none
    /// anyway — see ``MergedCommunityTransport/commonsPhotos(for:along:downloadingInto:progress:)``.
    /// Asked here rather than as well, so a published hike's preview starts no
    /// task at all.
    ///
    /// **A failure is invisible**, for the reason a contributions failure is:
    /// a route with no photographs on Commons and one whose photographs did
    /// not arrive look the same, and neither is a thing the hiker can act on.
    /// The spinner, the caption and any placeholders go with it.
    func loadCommonsPhotos(along route: [RouteCoordinate]) {
        guard listing.isCurated else { return }
        // Before the task, so the spinner is up in the same pass as the page.
        session.commonsArrivals = CommonsPhotoArrivals()
        session.commonsTask = Task {
            // On every way out: answered, empty, failed or cancelled. A
            // spinner left behind would say photographs are still coming.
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
                Self.commonsLogger.debug(
                    "Could not load Commons photos: \(error.publicLogText, privacy: .public)"
                )
                return
            }
            guard !Task.isCancelled, !photos.isEmpty else { return }
            // Onto the detail on screen now, for the reason the contributions
            // are: a retry replaces `phase`, and the contributions may have
            // landed on it while these were on their way.
            guard case .loaded(var detail) = session.phase else { return }
            // Every one of them has landed on it already when the source
            // reported them, and this writes nothing; a source that reports
            // nothing lands them all here, at once.
            if detail.commonsPhotos != photos {
                detail.commonsPhotos = photos
                withAnimation { session.phase = .loaded(detail) }
            }
            // The whole merged set again, so the map's pins and the strip are
            // one answer — see ``publishPhotoPins(_:)``.
            publishPhotoPins(visible(detail))
        }
    }

    /// One report from the Commons question: the strip takes in what it says,
    /// and the map stands a pin for each photograph that joined the strip.
    ///
    /// Nothing for a visit that has ended, whose map belongs to whatever
    /// replaced it.
    func receive(_ progress: CommonsRouteProgress) {
        guard !Task.isCancelled else { return }
        let joined = withAnimation { session.record(progress) }
        guard let joined else { return }
        // The whole merged set, as at the end, so a pin never stands for a
        // photograph the strip does not have. The strip only grows at its
        // end, so the map adds pins and leaves the others standing — see
        // ``MapView/Coordinator/applyCommunityPhotoPins(_:on:)``.
        publishPhotoPins(visible(joined))
    }

    /// The strip's heading, with a small spinner beside it while Commons is
    /// still being asked: the shape Settings gives a list it is still
    /// filling, such as Wi-Fi's networks.
    ///
    /// The heading says what the spinner shows, as its value, and the spinner
    /// is hidden: a stop of its own would say something is in progress and
    /// not what.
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

    /// What the strip says before it knows how many photographs are coming:
    /// that it is looking, and nothing about how many there will be, which
    /// can still be none.
    var commonsSearchCaption: some View {
        Text("Looking for photos along the trail…")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("community-commons-searching")
    }

    /// Whose photographs these are, under the strip that shows them.
    ///
    /// One sentence for the set, because each picture's own credit is on its
    /// page in the gallery — who took it, its licence, and a link to both —
    /// and a strip of 96-point tiles has no room for twelve of them. Drawn
    /// only when there is a Commons photograph in the strip, for the reason
    /// ``curatedAttribution`` is drawn only for a curated route: a credit for
    /// nothing credits nothing.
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
