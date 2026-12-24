//
//  HikePhotoSection.swift
//  OpenHikes
//
//  The photo section of a hike's detail screen: a strip of the hike's photos,
//  and the offer to go and find some.
//
//  The offer is there on every hike. One that came and went with a property of
//  the route the hiker cannot see would be a feature they conclude does not
//  exist, so the sheet explains the hike it cannot help.
//
//  Its own view, so that taking a photo, which writes `hike.photos`, redraws a
//  row of thumbnails and not the chart and the stats beside it.
//

import Algorithms
import OpenHikesData
import SwiftUI

struct HikePhotoSection: View {
    let hike: Hike
    /// The hike's line as its screen read it, off the main actor. This body is
    /// drawn again by every save to the store, and reading `hike.route` here
    /// would decode the whole line on the main actor each time.
    let line: ShownLine
    /// *Find Photos of This Hike*: whether its sheet is up and the search
    /// behind it, held where a rotation keeps it — see
    /// ``PhotoDiscoverySession``.
    @Bindable var discovery: PhotoDiscoverySession
    /// Commons' photographs along a hike that has none, asked for the first
    /// time it is opened, and held where a rotation keeps the question.
    let commons: HikeCommonsPhotos
    /// Where the hiker's switch for ``commons`` is read. In this body, so
    /// turning it off redraws this section and nothing above it.
    let settings: StoredSettings
    var store: HikePhotoStore = .shared
    /// Opens the viewer at a photo.
    var onOpen: (HikePhoto) -> Void

    /// Whether the caption can promise a scan, kept across the passes that
    /// change only `hike.photos` — see ``PhotoMatchAvailability``.
    @State private var availability = PhotoMatchAvailability()

    var body: some View {
        // Ordered once and handed down, because `orderedPhotos` sorts.
        let photos = hike.orderedPhotos
        let isSearchingCommons = commons.isSearching
        let commonsRequest = HikeCommonsPhotos.Request(hike: hike, line: line, isEnabled: settings.addsCommonsPhotos)
        return VStack(alignment: .leading, spacing: 12) {
            heading(isSearchingCommons: isSearchingCommons)

            if !photos.isEmpty {
                gallery(photos)
            } else if isSearchingCommons {
                commonsSearchCaption
            }

            if photos.contains(where: { $0.license != nil }) {
                commonsAttribution
            }

            // Once the line has landed: until then there is no telling whether
            // it can be matched.
            if let route = line.current?.route {
                Text(caption(for: photos, canMatch: availability.canMatchLibraryPhotos(hike, along: route)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        // Keyed on the question being owed, the line and the hiker's switch, so
        // a new line or the switch turned off withdraws a question that is out.
        // The question is the session's, so a rotation that ends this task
        // leaves it running — see ``HikeCommonsPhotos``.
        .task(id: commonsRequest) {
            guard commonsRequest.isEnabled else {
                commons.withdraw()
                return
            }
            commons.withdraw(unlessAbout: commonsRequest.lineRevision)
            guard commonsRequest.isOwed, let shown = HikeCommonsPhotos.Line(shown: line) else { return }
            commons.searchIfOwed(hike, along: shown) { [settings] in settings.addsCommonsPhotos }
        }
        // Told when the sheet has gone, which a rotation does too: the session
        // tells the two apart — see ``PhotoDiscoverySession/closed()``.
        .sheet(isPresented: $discovery.isPresented, onDismiss: discovery.closed) {
            PhotoDiscoverySheet(hike: hike, session: discovery)
        }
    }

    /// The heading, with the section's one action on its trailing edge, or
    /// under it where the two do not fit one line.
    private func heading(isSearchingCommons: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                title(isLoading: isSearchingCommons)
                Spacer(minLength: 0)
                discoverButton
            }
            VStack(alignment: .leading, spacing: 4) {
                title(isLoading: isSearchingCommons)
                discoverButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The heading, with a small spinner beside it while Commons is asked. The
    /// heading says so as its value, and the spinner is hidden.
    private func title(isLoading: Bool) -> some View {
        HStack(spacing: 8) {
            Text("Photos")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(isLoading ? String(localized: "Loading") : "")
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
        }
    }

    /// What the section says while Commons is asked and nothing has landed.
    /// Nothing about how many there will be, which can still be none.
    private var commonsSearchCaption: some View {
        Text("Looking for photos along the trail…")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("hike-commons-searching")
    }

    /// Whose photographs these are, once any came with a license. Each one's
    /// own credit is on its page in the viewer.
    private var commonsAttribution: some View {
        Text("Photos from Wikimedia Commons, each under its own license. Open one to see who took it.")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("hike-commons-attribution")
    }

    /// The offer to go and find photographs of this walk, on every hike — see
    /// this file's header. Asking it of a route that cannot be matched costs no
    /// permission prompt: see ``PhotoDiscoveryController/Phase/unsupported``.
    private var discoverButton: some View {
        Button("Find Photos of This Hike", systemImage: "magnifyingglass") {
            // In the tap, before the sheet's first pass reads the controller —
            // see ``PhotoDiscoverySession/start()``.
            discovery.start()
        }
        // Plain words in the accent color, as a heading's action is on a Maps
        // card. Glass is for the card's main actions.
        .font(.subheadline)
        .buttonStyle(.borderless)
        .minimumTapTarget()
        // Not prefixed `hike-photo-`: a query counting tiles by that prefix
        // would count this button.
        .accessibilityIdentifier("photo-discovery-button")
    }

    /// The horizontal strip of thumbnails.
    ///
    /// The pins are not claimed from here: the strip is only on the *Details*
    /// face, and the pins outlast a flip to *History* — see
    /// ``HikePhotoPinClaim``.
    ///
    /// **`LazyHStack`, because this strip has no cap**: a day on a trail can
    /// hand back a hundred photos, and a plain `HStack` would start every
    /// tile's decode at once. It is also what gives a scrolled-off tile a
    /// decode to cancel.
    private func gallery(_ photos: [HikePhoto]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: PhotoTileMetrics.spacing) {
                ForEach(photos.indexed(), id: \.element.id) { index, photo in
                    Button {
                        onOpen(photo)
                    } label: {
                        HikePhotoThumbnail(
                            photo: photo,
                            store: store,
                            size: PhotoTileMetrics.stripTileSize,
                            cornerRadius: PhotoTileMetrics.cornerRadius,
                            label: Self.label(for: photo, at: index, among: photos.count)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("hike-photo-\(photo.id.uuidString)")
                }
            }
            // Room for the shadows, and for a scroll to start at the row's
            // edge.
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .followsPhotoGallery { $0.hikePhotoID }
        // On the strip and not on the `VStack` around it, whose identifier
        // would replace this one.
        .accessibilityIdentifier("hike-photo-strip")
    }

    /// The line under the strip and the button, which says whether the button
    /// can do anything here. Told whether the route can be matched, because the
    /// question walks the whole route — see ``PhotoMatchAvailability``.
    private func caption(for photos: [HikePhoto], canMatch: Bool) -> String {
        guard canMatch else {
            return String(
                localized: """
                    This hike\u{2019}s route doesn\u{2019}t record when each point was \
                    reached, so photos can\u{2019}t be matched to it by time. Hike it \
                    with OpenHikes and they can.
                    """
            )
        }
        guard !photos.isEmpty else {
            return String(
                localized: """
                    OpenHikes can find photos in your library taken during this hike, \
                    and pin each one to the trail.
                    """
            )
        }
        return footnote(
            count: photos.count,
            anchored: photos.count(where: \.isAnchored)
        )
    }

    /// A tile's position in the walk. Why there is no picture, where there is
    /// none, is added by the tile, because the answer costs a disk read, and a
    /// tile reporting it to its parent would redraw the whole strip.
    ///
    /// Takes the position rather than finding it: a `firstIndex(of:)` per tile
    /// costs a square of the strip's length on every pass.
    private static func label(for photo: HikePhoto, at index: Int, among count: Int) -> String {
        let place = photo.isAnchored
            ? String(localized: "pinned to the trail")
            : String(localized: "not pinned to the trail")
        return String(
            localized: "Photo \(index + 1) of \(count), \(place)"
        )
    }

    private func footnote(count: Int, anchored: Int) -> String {
        guard anchored < count else {
            return String(
                localized: "Tap a photo to see it, and where on the trail it was taken."
            )
        }
        guard anchored > 0 else {
            return String(
                localized: "None of these has a place on the trail."
            )
        }
        return String(
            localized: "\(anchored) of \(count) have a place on the trail."
        )
    }
}

/// One square of the strip.
///
/// `.task(id:)` rather than `onAppear`: tiles are reused as the strip scrolls,
/// and a reused one must not show the previous photo until its own lands. See
/// ``HikePhotoLoader/thumbnail(for:in:show:)`` for what a cancelled load
/// writes.
struct HikePhotoThumbnail: View {
    let photo: HikePhoto
    let store: HikePhotoStore
    let size: CGFloat
    let cornerRadius: CGFloat
    /// What the button around this tile is called, before the tile knows
    /// whether it can draw the photo.
    let label: String

    @State private var display = PhotoDisplay.loading
    /// Raised when the gallery over this tile has brought the file it lacked.
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let picture {
                Image(photoImage: picture)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .photoTileClip(cornerRadius: cornerRadius)
        .photoGallerySource(.hike(photo.id), image: picture, cornerRadius: cornerRadius) { attempt += 1 }
        // The button around the picture has no label of its own.
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .task(id: HikePhotoLoader.Attempt(photo: photo.id, count: attempt)) {
            await HikePhotoLoader.thumbnail(for: photo, in: store) { display = $0 }
        }
    }

    private var picture: PhotoImage? {
        guard case .ready(let loaded) = display else { return nil }
        return loaded.image
    }

    /// A glyph on a flat fill, never a spinner: a thumbnail already on disk
    /// arrives within a frame or two, and a spinner that appears and vanishes
    /// reads as a glitch. The generic glyph means "in a moment", and any other
    /// says why there is no picture.
    private var placeholder: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: Self.symbol(for: display))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
    }

    private static func symbol(for display: PhotoDisplay) -> String {
        switch display {
        case .loading, .ready: "photo"
        case .unavailable(let reason): reason.symbolName
        }
    }

    private var accessibilityLabel: String {
        switch display {
        case .loading, .ready: label
        case .unavailable(let reason): reason.spoken(after: label)
        }
    }
}

extension Image {
    /// Bridges the platform image type the store decodes into.
    init(photoImage: PhotoImage) {
        #if canImport(UIKit)
        self.init(uiImage: photoImage)
        #elseif canImport(AppKit)
        self.init(nsImage: photoImage)
        #endif
    }
}
