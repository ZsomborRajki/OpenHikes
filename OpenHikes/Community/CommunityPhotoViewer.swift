//
//  CommunityPhotoViewer.swift
//  OpenHikes
//
//  A shared hike's photographs, one at a time and full screen, opened out of
//  the tile that was touched (``PhotoGallery``).
//
//  - **No *Delete* and no *Try Again***: the files are somebody else's,
//    downloaded minutes ago into a directory the preview owns.
//  - **The files belong to the preview under it** (``CommunityHikeView``),
//    which stays on the sheet's stack and keeps them from being deleted.
//  - **Over a preview it reads the visit's photographs as they stand now**
//    (``Live``), because a curated route's Commons photographs land one at a
//    time.
//  - **A page is named by its file and not by its place**, which moves when
//    contributions land ahead of it.
//

import CoreLocation
import OpenHikesData
import SwiftUI

struct CommunityPhotoViewer: View {
    /// Every downloaded photograph of the hike, in strip order, as the strip
    /// held them when it was tapped. ``live`` has newer ones where it is set.
    let photos: [CommunityGalleryPhoto]
    /// The one the strip was tapped on, by its file. Only the opening position.
    let startFile: URL
    var mapController: MapController
    /// The hike they are of, for the caption, or `nil` for none.
    var listing: CommunityListing?
    /// Told as *Show on map* is pressed, so that the sheet gets out of the way.
    var onShowOnMap: () -> Void = { /* no-op default */ }
    /// Where the preview's photo pins are published, so that *Show on map* can
    /// open one. `nil` where there is no map.
    var community: CommunityBrowser?
    /// The preview's photographs as they stand now, or `nil` where ``photos``
    /// is all there will be.
    var live: Live?
    /// What the per-photograph menu needs, or `nil` for a launch without a
    /// transport, which could not keep what the menu offers.
    var actions: Context?

    /// The page on screen, by its file. ``PhotoPagePosition`` says why the bars
    /// do not always describe the page the scroll view reports.
    @State private var page = PhotoPagePosition<URL>()
    @State private var didRestoreStart = false
    /// Holds the gallery on its page while a takedown is out. Turned to another
    /// contributor's photograph, the answer would send the reviewer to that
    /// one's menu to try again.
    @State private var isTakingDown = false

    @Environment(\.photoGallery) private var gallery

    var body: some View {
        // Read once a pass, so that the pages, the title and the buttons agree.
        let shown = live?.photos(otherwise: photos) ?? photos
        let file = page.current(opening: startFile)
        let current = shown.first { $0.fileURL == file }
        return PhotoGalleryScreen(
            title: title(current, in: shown),
            caption: current.flatMap { PhotoGalleryCaption.photo($0, of: listing) },
            identifier: "community-photo-viewer"
        ) {
            pages(shown)
        } actions: {
            toolbarContent(current)
        }
        .onAppear {
            // A scroll position set before the scroll view exists is ignored,
            // so the opening page is set on the first appearance and never
            // again.
            guard !didRestoreStart else { return }
            didRestoreStart = true
            page.reported = shown.contains { $0.fileURL == startFile } ? startFile : shown.first?.fileURL
        }
        .onChange(of: page.reported) { _, file in
            // A scroll view may report nil while its host is being removed.
            guard let file else { return }
            gallery?.turn(to: .file(file))
        }
        .onChange(of: gallery?.step) { _, request in
            guard let request else { return }
            step(by: request.offset, in: shown)
        }
    }

    // MARK: - Pages

    private func pages(_ gallery: [CommunityGalleryPhoto]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(gallery, id: \.fileURL) { photo in
                    CommunityPhotoPage(
                        photo: photo,
                        // No bigger than the file, or `ImageIO` would upscale.
                        maxPixelSize: CommunityPublisher.photoMaxPixelSize,
                        label: Self.label(for: photo, of: gallery.count)
                    )
                    .containerRelativeFrame(.horizontal)
                    .id(photo.fileURL)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.photoPages)
        .scrollIndicators(.hidden)
        .scrollDisabled(isTakingDown)
        .scrollPosition(id: $page.reported)
    }

    // MARK: - Controls

    @ToolbarContentBuilder
    private func toolbarContent(_ current: CommunityGalleryPhoto?) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let current, let coordinate = current.coordinate {
                ShowPhotoSpotButton(identifier: "community-photo-show-on-map-button") {
                    mapController.showPhotoSpot(coordinate)
                    community?.selectPhotoPin(current.fileURL)
                    onShowOnMap()
                }
                // Its pin is off the map, and leaving loses the menu that
                // finishes the takedown.
                .disabled(isOffTheHike(current))
            }
        }
        // Apart from the menu, which is not another way to show where this was.
        GlassToolbarSpacer(placement: .topBarTrailing)
        // Absent for the hike author's own photographs: a report or a block
        // over one of those is about the hike, and the hike's screen has both.
        ToolbarItem(placement: .topBarTrailing) {
            if let contribution = current?.contribution, let actions {
                CommunityPhotoActions(
                    contribution: contribution,
                    listing: actions.listing,
                    blockList: actions.blockList,
                    transport: actions.transport,
                    review: actions.review,
                    isTakingDown: $isTakingDown,
                    // A block or a takedown has made what is on screen untrue.
                    onLeave: { gallery?.close(.withItsPhotograph) }
                )
            }
        }
    }

    private func isOffTheHike(_ photo: CommunityGalleryPhoto) -> Bool {
        guard let contribution = photo.contribution, let review = actions?.review else { return false }
        return review.takenDownContributions.contains(contribution.contributionID)
    }

    /// What the per-photograph menu needs. Together, because they mean nothing
    /// apart.
    struct Context {
        var listing: CommunityListing
        var blockList: CommunityBlockList
        var transport: any CommunityTransporting
        /// Whether a takedown may be offered, and what the trail behind must
        /// stop drawing after one
        /// (``CommunityReviewQueue/takenDownContributions``). `nil` in a launch
        /// without a transport.
        var review: CommunityReviewQueue?
    }

    /// A preview's photographs as they stand now: what the strip shows, and any
    /// taken down since this was made.
    struct Live {
        private let session: CommunityPreviewSession
        private let blockList: CommunityBlockList
        /// Taken down before the gallery opened. A set taken down in it keeps
        /// its pages, whose menu is the only way to finish a takedown that half
        /// failed. A whole one closes the gallery.
        private let takenDown: Set<String>

        init(session: CommunityPreviewSession, blockList: CommunityBlockList, review: CommunityReviewQueue?) {
            self.session = session
            self.blockList = blockList
            takenDown = review?.takenDownContributions ?? []
        }

        /// The photographs to page through now, or `opening` before the visit
        /// has a detail.
        func photos(otherwise opening: [CommunityGalleryPhoto]) -> [CommunityGalleryPhoto] {
            guard case .loaded(let detail) = session.phase else { return opening }
            return detail.excluding(authors: blockList.blockedIDs, contributions: takenDown).galleryPhotos
        }
    }

    // MARK: - Titles

    private func title(_ current: CommunityGalleryPhoto?, in gallery: [CommunityGalleryPhoto]) -> String {
        guard let current else {
            return String(localized: "Photo")
        }
        return String(localized: "\(current.index + 1) of \(gallery.count)")
    }

    /// What a page is called: its place in the walk, whose it is and when it
    /// was taken.
    private static func label(for photo: CommunityGalleryPhoto, of count: Int) -> String {
        var place = String(localized: "Photo \(photo.index + 1) of \(count)")
        // Before the capture time, because the credit is otherwise at the foot
        // of the screen.
        if let credit = photo.credit {
            place = String(localized: "\(place), by \(credit)")
        }
        guard let takenAt = photo.pin?.capturedAt else { return place }
        return String(localized: "\(place), taken \(HikeFormat.timestamp(takenAt))")
    }

    // MARK: - Actions

    /// The page `offset` steps away, by its file, or `nil` at either end.
    private func destination(by offset: Int, in gallery: [CommunityGalleryPhoto]) -> URL? {
        let file = page.current(opening: startFile)
        guard let position = gallery.firstIndex(where: { $0.fileURL == file }) else { return nil }
        let target = position + offset
        return gallery.indices.contains(target) ? gallery[target].fileURL : nil
    }

    private func step(by offset: Int, in gallery: [CommunityGalleryPhoto]) {
        guard !isTakingDown, let target = destination(by: offset, in: gallery) else { return }
        withAnimation { page.reported = target }
    }
}

/// One full-bleed page. A view of its own, so that its `.task(id:)` is
/// cancelled when the page is recycled, and paging does not redraw the bars.
private struct CommunityPhotoPage: View {
    let photo: CommunityGalleryPhoto
    let maxPixelSize: Int
    /// What this page is called. The viewer knows how many there are.
    let label: String

    @State private var image: PhotoImage?
    @State private var didFinishDecoding = false

    @Environment(\.photoGallery) private var gallery

    /// The picture, or while it is decoded the one its tile already has of it.
    private var picture: PhotoImage? {
        image ?? (didFinishDecoding ? nil : gallery?.sources.image(for: .file(photo.fileURL)))
    }

    var body: some View {
        ZStack {
            if let picture {
                PhotoZoomPage(source: .file(photo.fileURL), image: picture, label: label)
            } else {
                // Nothing before the decode lands: a spinner for a frame or two
                // reads as a glitch.
                Color.clear
                    .overlay { if didFinishDecoding { unreadable } }
                    .accessibilityElement()
                    .accessibilityLabel(accessibilityLabel)
                    .photoGalleryPlaceholder()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: photo.fileURL) {
            // Both halves of the answer through the hand-off, so that a decode
            // this page has moved on from writes neither.
            await CommunityPhotoTile.decode(photo.fileURL, maxPixelSize: maxPixelSize) { decoded in
                image = decoded
                didFinishDecoding = true
            }
        }
    }

    /// Said once, with no retry: the file is on this device, and a second
    /// decode would answer the same.
    private var unreadable: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
            Text("This photograph couldn\u{2019}t be opened.")
                .font(.subheadline)
        }
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private var accessibilityLabel: String {
        guard didFinishDecoding else { return label }
        return String(localized: "\(label), unavailable")
    }
}
