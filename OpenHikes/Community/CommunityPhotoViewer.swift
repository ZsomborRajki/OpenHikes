//
//  CommunityPhotoViewer.swift
//  OpenHikes
//
//  A shared hike's photographs, one at a time and full screen.
//
//  The strip on ``CommunityHikeView`` is a row of 96-point squares, which is
//  enough to count photographs and not enough to look at one. Somebody
//  deciding whether to walk a stranger's trail is deciding on the pictures as
//  much as on the numbers, so the strip opens the same way the hiker's own
//  gallery does: over everything, out of the tile that was touched. See
//  ``PhotoGallery`` for the opening and ``PhotoGalleryScreen`` for the bars.
//
//  ## What it does not share with the hiker's own
//
//  Three of that screen's affordances are about owning the photograph and have
//  no meaning here. There is no *Delete*: these files are somebody else's, and
//  the copy on this device is a download the preview below deletes on its way
//  out. There is no *Try Again* and no missing-file state either — the two
//  cases ``PhotoDisplay`` exists to tell apart are about
//  ``HikePhotoStore``'s directory and a hike walked on another phone, and
//  neither is reachable for a file this process wrote minutes ago. A decode
//  that fails here says so once and offers nothing, which is all there is to
//  offer.
//
//  What it does share is *where was this taken*, and that one earns its
//  place twice over: a shared photograph carries a coordinate in the
//  submission's pins, and the map under this is already drawing it — see
//  `MapCommunityPhotoAnnotations.swift`. So the button frames the camera on
//  the pin and opens it, and puts the gallery away.
//
//  ## Why it is handed the pictures
//
//  Because there is nowhere else to get them. They are files in a directory
//  ``CommunityHikeView`` owns per visit, and the detail holding them never
//  leaves that screen. The preview stays on the sheet's stack under the
//  gallery, which is what stops those files being collected while this screen
//  is drawing them.
//
//  What it is handed is what the strip held at the tap. Over a preview, the
//  gallery reads the visit's photographs as they stand now instead — see
//  ``Live`` — because a curated route's Commons photographs land one at a
//  time, and a hiker who opened the first before the rest were in would
//  otherwise be held at *1 of 1*. It pages by file for the same reason: the
//  contributions can land after the first Commons photographs and move every
//  one along, and a page named by its place would change under the hiker.
//

import CoreLocation
import OpenHikesData
import SwiftUI

struct CommunityPhotoViewer: View {
    /// Every downloaded photograph of the hike, in strip order, as the strip
    /// held them when it was tapped. What the gallery pages through unless
    /// ``live`` has newer.
    let photos: [CommunityGalleryPhoto]
    /// The one the strip was tapped on, by its file. Only the opening
    /// position.
    let startFile: URL
    var mapController: MapController
    /// The hike they are of, which the caption names: `nil` for photographs
    /// that belong to none.
    var listing: CommunityListing?
    /// Told as *Show on map* is pressed, so the sheet gets out of the way of
    /// the pin it opens.
    var onShowOnMap: () -> Void = { /* no-op default */ }
    /// Where the preview's photo pins are published, so *Show on map* can open
    /// the one it is sending the reviewer to. `nil` in a preview or a test with
    /// no map behind it.
    var community: CommunityBrowser?
    /// The preview's photographs as they stand now, for a gallery opened over
    /// a preview still downloading them, or `nil` where ``photos`` is all
    /// there will be.
    var live: Live?
    /// Everything the per-photograph menu needs, or `nil` for a launch without
    /// a transport — where the menu would be a promise the launch cannot keep,
    /// exactly as the share button is absent rather than disabled.
    ///
    /// One optional value rather than four optional properties, because the
    /// four are meaningful only together: a block list with no way to report,
    /// or a reviewer flag with no transport behind it, is a menu that can
    /// offer something it cannot do. See ``CommunityPhotoActions``.
    var actions: Context?

    /// No bigger than the file: ``CommunityPublisher/photoMaxPixelSize``
    /// re-encodes every published photograph to 1600 points on its long edge,
    /// so asking for more would be asking `ImageIO` to upscale.
    private static let pageMaxPixelSize = 1600

    /// The page on screen, by its file and not its position, which moves when
    /// photographs land ahead of it.
    @State private var currentFile: URL?
    /// The last page the scroll view named, which the bars go on describing
    /// through the moment after opening when it names none. See
    /// ``HikePhotoViewer``'s, which is the same.
    @State private var lastPageFile: URL?
    @State private var didRestoreStart = false

    @Environment(\.photoGallery) private var gallery

    var body: some View {
        // Read once a pass, so the pages, the title and the buttons are all
        // drawn from the same answer.
        let shown = live?.photos(otherwise: photos) ?? photos
        let current = pageFile.flatMap { file in shown.first { $0.fileURL == file } }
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
            // Assigning the scroll position before the scroll view exists is
            // ignored, so the opening page is set on the first appearance and
            // never again.
            guard !didRestoreStart else { return }
            didRestoreStart = true
            currentFile = shown.contains { $0.fileURL == startFile } ? startFile : shown.first?.fileURL
        }
        .onChange(of: currentFile) { _, file in
            // A scroll view may report nil while its host is being removed.
            guard let file else { return }
            lastPageFile = file
            gallery?.turn(to: .file(file))
        }
        .onChange(of: gallery?.step) { _, request in
            guard let request else { return }
            step(by: request.offset, in: shown)
        }
    }

    // MARK: - Pages

    /// Each page named by its file, so a photograph landing ahead of the one
    /// on screen moves it along rather than putting another in its place.
    private func pages(_ gallery: [CommunityGalleryPhoto]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(gallery, id: \.fileURL) { photo in
                    CommunityPhotoPage(
                        photo: photo,
                        maxPixelSize: Self.pageMaxPixelSize,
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
        .scrollPosition(id: $currentFile)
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
            }
        }
        // Split from the menu below rather than grouped with it, for the
        // reason ``HikePhotoViewer``'s pair is: report, block and take down are
        // not another facet of *show me where this was*, and one glass capsule
        // around both would say they were. See ``GlassToolbarSpacer``.
        GlassToolbarSpacer(placement: .topBarTrailing)
        // Drawn for a contributed photograph and **absent** for the hike
        // author's own, which is not a simplification: reporting or blocking
        // over one of those is about the hike, and the hike's own screen
        // under this one already offers both. A second door to the same two actions
        // that named a different pair of records would be the bug this menu
        // exists to prevent.
        ToolbarItem(placement: .topBarTrailing) {
            if let contribution = current?.contribution, let actions {
                CommunityPhotoActions(
                    contribution: contribution,
                    listing: actions.listing,
                    blockList: actions.blockList,
                    transport: actions.transport,
                    review: actions.review,
                    // A block or a takedown has made what is on screen untrue.
                    onLeave: { gallery?.close(.withItsPhotograph) }
                )
            }
        }
    }

    /// What the per-photograph menu needs, gathered so the gallery can carry
    /// it without four properties of its own. See ``actions``.
    struct Context {
        var listing: CommunityListing
        var blockList: CommunityBlockList
        var transport: any CommunityTransporting
        /// The reviewer's own state, which answers two questions rather than
        /// one: whether a takedown may be offered at all, and — once one has
        /// happened — what the trail behind this gallery must stop drawing.
        /// See ``CommunityReviewQueue/takenDownContributions``.
        ///
        /// Optional because a launch without a transport has no queue either,
        /// which is every hosted suite and every UI scenario that did not ask
        /// for one.
        var review: CommunityReviewQueue?
    }

    /// A preview's photographs as they stand now, for a gallery opened before
    /// the last of them landed — see this file's header.
    ///
    /// Filtered as the strip filters them, through the same
    /// ``CommunityHikeDetail/visible(to:review:)``, so the gallery never pages
    /// through a photograph the strip has hidden. Read in this view's body,
    /// which is what puts a photograph that lands on the next page.
    struct Live {
        let session: CommunityPreviewSession
        let blockList: CommunityBlockList
        let review: CommunityReviewQueue?

        /// The photographs the strip shows now, or `opening` before the visit
        /// has a detail, when the route's own are all there is.
        func photos(otherwise opening: [CommunityGalleryPhoto]) -> [CommunityGalleryPhoto] {
            guard case .loaded(let detail) = session.phase else { return opening }
            return detail.visible(to: blockList, review: review).galleryPhotos
        }
    }

    // MARK: - Titles

    private func title(_ current: CommunityGalleryPhoto?, in gallery: [CommunityGalleryPhoto]) -> String {
        guard let current else {
            return String(localized: "Photo")
        }
        return String(localized: "\(current.index + 1) of \(gallery.count)")
    }

    /// What a page is called, which is its place in the walk and when it was
    /// taken.
    ///
    /// The capture time is the one fact about somebody else's photograph this
    /// app actually knows, and it is what the share sheet promised travelled
    /// with the picture — so saying it here is the app showing what it said it
    /// would carry, exactly as a map pin's subtitle does.
    private static func label(for photo: CommunityGalleryPhoto, of count: Int) -> String {
        var place = String(localized: "Photo \(photo.index + 1) of \(count)")
        // Spoken before the capture time, because *whose photograph is this*
        // is the fact about a picture that a screen-reader user would
        // otherwise have to leave it to find, at the foot of the screen.
        if let credit = photo.credit {
            place = String(localized: "\(place), by \(credit)")
        }
        guard let takenAt = photo.pin?.capturedAt else { return place }
        return String(localized: "\(place), taken \(HikeFormat.timestamp(takenAt))")
    }

    // MARK: - Actions

    /// The page the bars and the step buttons are about, and before the
    /// scroll view has named one the photograph the gallery was opened on.
    private var pageFile: URL? { currentFile ?? lastPageFile ?? startFile }

    /// The page `offset` steps away, by its file, or `nil` at either end.
    private func destination(by offset: Int, in gallery: [CommunityGalleryPhoto]) -> URL? {
        guard let position = gallery.firstIndex(where: { $0.fileURL == pageFile }) else { return nil }
        let target = position + offset
        return gallery.indices.contains(target) ? gallery[target].fileURL : nil
    }

    private func step(by offset: Int, in gallery: [CommunityGalleryPhoto]) {
        guard let target = destination(by: offset, in: gallery) else { return }
        withAnimation { currentFile = target }
    }
}

/// One full-bleed page.
///
/// Separate from the viewer so paging redraws a page rather than the toolbar,
/// the title and the button pill with it — and so the `.task(id:)` that
/// decodes belongs to the page that needs it and is cancelled when that page
/// is recycled.
private struct CommunityPhotoPage: View {
    let photo: CommunityGalleryPhoto
    let maxPixelSize: Int
    /// What this page is called. Composed by the viewer, which is the only
    /// thing that knows how many there are.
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
                // Before the decode lands: nothing at all, on the black. A
                // spinner that appears and vanishes within a frame or two
                // reads as a glitch, which is the argument
                // ``CommunityPhotoTile`` makes about the same files one size
                // down.
                Color.clear
                    .overlay { if didFinishDecoding { unreadable } }
                    .accessibilityElement()
                    .accessibilityLabel(accessibilityLabel)
                    .photoGalleryPlaceholder()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: photo.fileURL) {
            // Both halves of the answer through the hand-off, so a decode
            // this page has moved on from — scrolled away from before it
            // landed — writes neither the picture nor the word that it
            // failed over the newer decode's.
            await CommunityPhotoTile.decode(photo.fileURL, maxPixelSize: maxPixelSize) { decoded in
                image = decoded
                didFinishDecoding = true
            }
        }
    }

    /// Said once, with nothing offered.
    ///
    /// Retry is what the hiker's own viewer offers, and it is worth offering
    /// there because an unreadable file is often temporary — bytes still
    /// coming down from a restore, a volume that was not mounted. Neither is
    /// reachable for a file this process downloaded minutes ago into a
    /// directory it owns, so a button here could only re-run a decode that has
    /// already answered.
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
