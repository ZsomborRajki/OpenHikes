//
//  CommunityPhotoViewer.swift
//  OpenHikes
//
//  A shared hike's photographs, one at a time and as large as the sheet will
//  allow.
//
//  The strip on ``CommunityHikeView`` is a row of 96-point squares, which is
//  enough to count photographs and not enough to look at one. Somebody
//  deciding whether to walk a stranger's trail is deciding on the pictures as
//  much as on the numbers, so the strip opens the same way the hiker's own
//  gallery does — see ``HikePhotoViewer``, whose shape this follows
//  deliberately: pushed onto the sheet's navigation stack rather than
//  presented as a cover, because a cover over a detented sheet tears the sheet
//  down when it dismisses; paged through a horizontally paged `ScrollView`
//  rather than a `TabView`, so a swipe and the two buttons drive one
//  `scrollPosition` and cannot disagree; and asking for the whole sheet
//  through ``SheetRoute/prefersFullHeight``, because a picture in the medium
//  detent is a stamp.
//
//  ## What it does not inherit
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
//  What it does inherit is *where was this taken*, and that one earns its
//  place twice over: a shared photograph carries a coordinate in the
//  submission's pins, and the map behind this sheet is already drawing it —
//  see `MapCommunityPhotoAnnotations.swift`. So the button frames the camera on
//  the pin rather than dropping a marker of its own, which is the one real
//  difference from ``HikePhotoViewer``'s: the hiker's own gallery has to put
//  a dot somewhere, and this one is being asked to go and look at a pin that
//  is already standing there.
//
//  ## Why the pictures arrive in the route
//
//  Because there is nowhere else to get them. They are files in a directory
//  ``CommunityHikeView`` owns per visit, the detail holding them never leaves
//  that screen, and the sheet that builds this destination has no transport
//  and no download of its own. Carrying them is also what keeps the preview
//  underneath on the stack, which is what stops those files being collected
//  while this screen is drawing them — see ``SheetRoute/communityPhoto(_:_:_:)``.
//
//  What the route carries is what the strip held at the tap. Over a preview,
//  the gallery reads the visit's photographs as they stand now instead — see
//  ``Live`` — because a curated route's Commons photographs land one at a
//  time, and a hiker who opened the first before the rest were in would
//  otherwise be held at *1 of 1*. It pages by file for the same reason: the
//  contributions can land after the first Commons photographs and move every
//  one along, and a page named by its place would change under the hiker.
//

import CoreLocation
import MapKit
import OpenHikesData
import SwiftUI

/// The page a shared hike's gallery is resting on, retained while its route is
/// on the sheet's stack.
///
/// The job ``PhotoViewerSelection`` does for the hiker's own gallery, and a
/// separate type rather than a second field on it because the two identify a
/// page differently: a ``HikePhoto`` has a `UUID`, and one of somebody else's
/// photographs has nothing but the file this visit downloaded it into —
/// which is the same thing its pin is paired by. Not its position, which
/// moves when photographs land ahead of it. See ``SheetPresentation``, which
/// holds both and releases each with its route.
final class CommunityPhotoSelection {
    var currentFile: URL?
}

struct CommunityPhotoViewer: View {
    /// Every downloaded photograph of the hike, in strip order, as the strip
    /// held them when it was tapped. What the gallery pages through unless
    /// ``live`` has newer.
    let photos: [CommunityGalleryPhoto]
    /// The one the strip was tapped on, by its place in ``photos``. Only the
    /// opening position — paging afterwards is remembered by ``selection``.
    let startIndex: Int
    var mapController: MapController
    /// Told just before this screen dismisses itself to show a photograph's
    /// place on the map, so the sheet gets out of the way rather than snapping
    /// back over the pin it was asked to reveal.
    var onShowOnMap: () -> Void = { /* no-op default */ }
    /// Where the preview's photo pins are published, so *Show on map* can open
    /// the one it is sending the reviewer to. `nil` in a preview or a test with
    /// no map behind it.
    var community: CommunityBrowser?
    var selection = CommunityPhotoSelection()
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
    /// Leaves the gallery, after a block or a takedown has made what it is
    /// showing untrue.
    var onLeave: () -> Void = { /* no-op default */ }

    /// No bigger than the file: ``CommunityPublisher/photoMaxPixelSize``
    /// re-encodes every published photograph to 1600 points on its long edge,
    /// so asking for more would be asking `ImageIO` to upscale.
    private static let pageMaxPixelSize = 1600

    /// The page on screen, by its file — see ``CommunityPhotoSelection``.
    @State private var currentFile: URL?
    @State private var didRestoreStart = false

    var body: some View {
        // Read once a pass, so the pages, the title and the buttons are all
        // drawn from the same answer.
        let gallery = live?.photos(otherwise: photos) ?? photos
        let current = currentFile.flatMap { file in gallery.first { $0.fileURL == file } }
        // The black surface and the bar that has to be told about it are
        // ``photoGalleryChrome()``, which the hiker's own gallery wears too.
        return pages(gallery)
            .photoGalleryChrome()
            .overlay { controls(current, in: gallery) }
            .navigationTitle(title(current, in: gallery))
            .toolbar { toolbarContent(current) }
        .accessibilityIdentifier("community-photo-viewer")
        .onAppear {
            // Assigning the scroll position before the scroll view exists is
            // ignored, so the opening page is set on the first appearance and
            // never again — a rotation that replaces the host comes back to
            // whatever the hiker was last looking at. The one tapped is found
            // in what the strip held at the tap, which its place counts in.
            guard !didRestoreStart else { return }
            didRestoreStart = true
            let restored = selection.currentFile ?? photos.first { $0.index == startIndex }?.fileURL
            currentFile = gallery.contains { $0.fileURL == restored } ? restored : gallery.first?.fileURL
        }
        .onChange(of: currentFile) { _, file in
            // A scroll view may report nil while its host is being removed.
            // Only an actual page replaces the remembered selection.
            if let file { selection.currentFile = file }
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
        .ignoresSafeArea(edges: .bottom)
    }

    // MARK: - Controls

    /// Previous and next, merged into one pill.
    ///
    /// Disabled rather than hidden at the two ends, for the reason the hiker's
    /// own gallery gives: a control that disappears moves the one beside it,
    /// and at the end of a gallery that would shift the button about to be
    /// pressed.
    ///
    /// **Automation reaches these two by label, not by identifier**, and the
    /// identifiers below are there for symmetry with ``HikePhotoViewer``
    /// rather than because anything can use them: this screen carries
    /// `community-photo-viewer` on the `ZStack`, and SwiftUI pushes a
    /// container's identifier down onto every descendant — so the leaf names
    /// inside it are smothered. The toolbar escapes that, which is why the
    /// map button's identifier does work. The same shape one screen over is
    /// why ``PhotoUITests`` asks for `app.buttons["Next photo"]`.
    ///
    /// A Wikimedia Commons photograph has its credit with the pill — above
    /// it upright, and at the leading edge on a screen turned on its side —
    /// laid out as the hiker's own gallery lays out the same capsule. See
    /// ``PhotoGalleryControls``. The credit's visibility is its own, since a
    /// licence is owed on a gallery of one as much as on a gallery of twelve.
    /// See ``PhotoLicenseCredit``.
    private func controls(_ current: CommunityGalleryPhoto?, in gallery: [CommunityGalleryPhoto]) -> some View {
        PhotoGalleryControls { placement in
            if let commons = current?.commons {
                PhotoLicenseCredit(author: commons.author, license: commons.license, placement: placement)
            }
        } steps: {
            PhotoStepControls(
                previousIdentifier: "community-previous-photo-button",
                nextIdentifier: "community-next-photo-button",
                // This gallery's own question about its own list.
                hasDestination: { destination(by: $0, in: gallery) != nil },
                step: { step(by: $0, in: gallery) }
            )
            // On the pill rather than on the controls, so an empty glass
            // capsule is not left behind on a gallery of one — and so a
            // credit beside it is not hidden with it.
            .photoStepVisibility(count: gallery.count)
        }
    }

    @ToolbarContentBuilder
    private func toolbarContent(_ current: CommunityGalleryPhoto?) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let current, let coordinate = current.coordinate {
                ShowPhotoSpotButton(
                    coordinate: coordinate,
                    mapController: mapController,
                    identifier: "community-photo-show-on-map-button"
                ) {
                    // Asked for here and answered after the dismiss — see
                    // ``CommunityBrowser/selectPhotoPin(_:)``.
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
        // over one of those is about the hike, and the hike's own screen one
        // push back already offers both. A second door to the same two actions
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
                    onLeave: onLeave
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
        let place = String(localized: "\(current.index + 1) of \(gallery.count)")
        // The credit goes in the title rather than under the picture, and it
        // is the only place it *can* go: the page is a photograph against
        // black edge to edge, and a caption drawn over it would sit on the
        // picture it is about. A hike author's own photographs carry none —
        // the screen this was pushed from is already headed with their name,
        // and repeating it on every page would say something new about
        // nothing.
        guard let credit = current.credit else { return place }
        return String(localized: "\(place) · by \(credit)")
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
        // is the fact a screen-reader user has no other way to reach: the
        // credit is drawn in the navigation title, which a page's own element
        // does not carry.
        if let credit = photo.credit {
            place = String(localized: "\(place), by \(credit)")
        }
        guard let takenAt = photo.pin?.capturedAt else { return place }
        return String(localized: "\(place), taken \(HikeFormat.timestamp(takenAt))")
    }

    // MARK: - Actions

    /// The page `offset` steps away, by its file, or `nil` at either end.
    private func destination(by offset: Int, in gallery: [CommunityGalleryPhoto]) -> URL? {
        guard let position = gallery.firstIndex(where: { $0.fileURL == currentFile }) else { return nil }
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

    @State private var image: Image?
    @State private var didFinishDecoding = false

    var body: some View {
        ZStack {
            if let image {
                image
                    .resizable()
                    .scaledToFit()
            } else if didFinishDecoding {
                unreadable
            }
            // Before the decode lands: nothing at all, on the black the viewer
            // already drew. A spinner that appears and vanishes within a frame
            // or two reads as a glitch, which is the argument
            // ``CommunityPhotoTile`` makes about the same files one size down.
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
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
        guard didFinishDecoding, image == nil else { return label }
        return String(localized: "\(label), unavailable")
    }
}
