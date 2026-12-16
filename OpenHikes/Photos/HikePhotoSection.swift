//
//  HikePhotoSection.swift
//  OpenHikes
//
//  The photo section of a hike's detail screen, above the surface breakdown
//  and below the numbers: a row of squares when there are photos, and the
//  offer to go and find some whether there are or not.
//
//  The section is unconditional. It used to render nothing at all on a hike
//  nobody had photographed, and then nothing but a button — each gated on a
//  property of the route the user cannot see. A control that appears on some
//  hikes and not others is a feature people conclude does not exist, which is
//  exactly what happened. It is always here now, and the one case it cannot
//  be honoured on is explained by the sheet it opens rather than by its
//  absence.
//
//  Its own view, for the reason every other section on that screen is its own
//  view — taking a photo writes `hike.photos`, and that write should redraw a
//  row of thumbnails rather than the elevation chart, the stats grid and the
//  whole action bar with it.
//
//  Each tile decodes on the concurrent executor and only then hands back an
//  image; nothing here touches a file on the main thread. A tile that hasn't
//  finished is a placeholder rather than a spinner, because a thumbnail that
//  is already on disk arrives within a frame or two and a spinner that appears
//  and vanishes reads as a glitch.
//
//  A hike with no photographs at all asks Wikimedia Commons for what it has
//  along the line the first time it is opened, and keeps it — see
//  ``HikeCommonsPhotos``. The heading carries a spinner while that question
//  is out, as the curated preview's does, and the strip fills as each
//  photograph lands. A line under the strip says whose they are.
//
//  A tile that never will finish is a different placeholder. Photo files stay
//  on the device the photo was added on — see *Settled decisions* in the
//  repository instructions — so on a second device the whole strip is photos
//  whose pixels are elsewhere, and a tile that says so is the difference
//  between an explanation and a row of broken pictures.
//

import Algorithms
import OpenHikesData
import SwiftUI

struct HikePhotoSection: View {
    let hike: Hike
    /// The hike's line as its screen read it, off the main actor, which the
    /// caption's question is asked of — see ``ShownLine``. This body is drawn
    /// again by every save to the store, and reading `hike.route` here decoded
    /// the whole line on the main actor each time (#1252).
    let line: ShownLine
    /// *Find Photos of This Hike*: whether its sheet is up and the search
    /// behind it. Kept by the hike's ``HikeDetailInteraction`` rather than in
    /// this section's state, because a turn of the phone builds the section
    /// again in the other host, and the sheet closed with the old one (#1462)
    /// — see ``PhotoDiscoverySession``. It is not kept for what a scan found:
    /// the button below resets it before each presentation, and
    /// ``PhotoDiscoveryController`` says why nothing of one presentation
    /// reaches the next.
    @Bindable var discovery: PhotoDiscoverySession
    /// Commons' photographs along a hike that has none, asked for the first
    /// time it is opened. Kept by the hike's ``HikeDetailInteraction`` for
    /// the reason ``discovery`` is: a turn builds this section again, and
    /// must not ask again. Its `isSearching` is read here, and so redraws
    /// this section and nothing above it.
    let commons: HikeCommonsPhotos
    /// Where the hiker's switch for ``commons`` is read — see
    /// ``SettingsKey/commonsPhotosEnabled``. Read in this body, so turning
    /// it off redraws this section and nothing above it.
    let settings: StoredSettings
    var store: HikePhotoStore = .shared
    /// Opens the viewer at a photo.
    var onOpen: (HikePhoto) -> Void

    /// Whether the caption can promise a scan, kept across the passes that
    /// change only `hike.photos` — see ``PhotoMatchAvailability``.
    @State private var availability = PhotoMatchAvailability()

    var body: some View {
        // Taking a photo writes `hike.photos`, and this is the body that
        // should absorb that write — not `HikeDetailView`'s, and not a strip
        // that re-renders once per tile decode.
        //
        // Ordered once and handed down. `orderedPhotos` sorts, and reading it
        // from both the strip and the caption below would sort twice for one
        // pass.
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

            // Once the line has landed: until then there is no telling
            // whether it can be matched, and a caption saying it could not
            // would be wrong as often as not.
            if let route = line.current?.route {
                Text(caption(for: photos, canMatch: availability.canMatchLibraryPhotos(hike, along: route)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        // Keyed on the line turning out to be owed the question, on the line
        // itself and on the hiker's switch, so a new line withdraws a question
        // about the old one whether or not it is owed one of its own, and the
        // switch turned off withdraws any. The question is the session's and
        // not this task's, so a turn that ends this task leaves it running —
        // see ``HikeCommonsPhotos``.
        .task(id: commonsRequest) {
            guard commonsRequest.isEnabled else {
                commons.withdraw()
                return
            }
            commons.withdraw(unlessAbout: commonsRequest.lineRevision)
            guard commonsRequest.isOwed, let shown = HikeCommonsPhotos.Line(shown: line) else { return }
            commons.searchIfOwed(hike, along: shown) { [settings] in settings.addsCommonsPhotos }
        }
        // Inside the sheet, like every other modal this app presents: the
        // bottom sheet is never taken down, and a view can only have one
        // presentation at a time, so a `.sheet` attached beside it would never
        // appear at all. This view is already inside it.
        //
        // The flag is the session's, so the section a turn builds in the
        // other host presents the sheet again. Told when the sheet has gone,
        // which a turn does too: the session tells a close from a turn —
        // see ``PhotoDiscoverySession/closed()``.
        .sheet(isPresented: $discovery.isPresented, onDismiss: discovery.closed) {
            PhotoDiscoverySheet(hike: hike, session: discovery)
        }
    }

    /// The heading, with the section's one action on its trailing edge, where
    /// a Maps card puts a section's own.
    ///
    /// The button stood on a line of its own between the strip and the
    /// caption, and each section that had one did the same, so the card read
    /// as headings, content and buttons in turn. Under the heading where the
    /// two do not fit one line: a larger text size, or a language whose words
    /// for the offer are longer.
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

    /// The heading, with a small spinner beside it while Commons is asked:
    /// the curated preview's heading, and the shape Settings gives a list it
    /// is still filling. The heading says what the spinner shows, as its
    /// value, and the spinner is hidden.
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

    /// What the section says while Commons is asked and nothing has landed:
    /// that it is looking, and nothing about how many there will be, which
    /// can still be none.
    private var commonsSearchCaption: some View {
        Text("Looking for photos along the trail…")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("hike-commons-searching")
    }

    /// Whose photographs these are, under the strip, once any of them came
    /// with a licence: the curated preview's sentence, because each
    /// picture's own credit is on its page in the viewer, and a strip of
    /// tiles has no room for a dozen of them.
    private var commonsAttribution: some View {
        Text("Photos from Wikimedia Commons, each under its own license. Open one to see who took it.")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("hike-commons-attribution")
    }

    /// The offer to go and find photographs of this walk, on every hike and in
    /// every state.
    ///
    /// It used to be hidden on a route without timestamps, on the argument
    /// that a button which could only report failure is worse than no button.
    /// That argument was wrong in practice: a control that comes and goes
    /// depending on a property of the route the user cannot see is a feature
    /// they cannot find, and "why is there no button here" is a worse question
    /// than "why did it find nothing". The sheet now has a state that answers
    /// the second one — see ``PhotoDiscoveryController/Phase/unsupported`` —
    /// and asking it costs no photo-library permission, because the timeline
    /// is built before access is requested.
    private var discoverButton: some View {
        Button("Find Photos of This Hike", systemImage: "magnifyingglass") {
            // In the tap, before the sheet's first pass reads the controller:
            // see ``PhotoDiscoverySession/start()``. The action runs on the
            // tap, not in this body, so the section still reads none of it.
            discovery.start()
        }
        // Plain words in the accent colour, as a heading's own action is on a
        // Maps card. Glass is for the card's main actions — see
        // ``SwiftUICore/View/sectionActionButtonStyle()``, which this was.
        .font(.subheadline)
        .buttonStyle(.borderless)
        .minimumTapTarget()
        // Deliberately not prefixed `hike-photo-`: every tile in the gallery
        // answers to that prefix, so a query counting tiles by it would count
        // a button that is not a photo as one.
        .accessibilityIdentifier("photo-discovery-button")
    }

    /// The horizontal strip of thumbnails, drawn only when there is at least
    /// one.
    ///
    /// The pins are not claimed from here: the strip is only on the *Details*
    /// face, and the pins have to outlast a flip to *History* — see
    /// ``HikePhotoPinClaim``.
    ///
    /// **`LazyHStack`, and on this strip it is the one that matters most.** A
    /// plain `HStack` builds every tile the moment the strip appears, so every
    /// tile's `.task` starts its decode at once — for a row that shows four.
    /// The other galleries in the app are capped at
    /// ``CommunityPublisher/maximumPhotos``; this one is not capped at all,
    /// because it is filled from the hiker's own library by
    /// ``PhotoDiscoverySheet`` and a day on a trail can hand back a hundred.
    /// It is also what makes ``HikePhotoThumbnail``'s `.task(id:)` mean what
    /// its own note says it means: there is no tile to recycle, and no decode
    /// to cancel by scrolling away from, unless the container is lazy.
    private func gallery(_ photos: [HikePhoto]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: PhotoTileMetrics.spacing) {
                // Enumerated rather than plain, so a tile is handed the
                // position it is already standing in. See
                // ``label(for:at:among:)``.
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
            // Room for the tiles' shadows and for a finger to start a
            // scroll from the very edge of the row.
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .followsPhotoGallery { $0.hikePhotoID }
        // On the strip and deliberately not on the `VStack` around it.
        // SwiftUI pushes a container's identifier down onto every
        // descendant, so an identifier here *and* one on the stack leaves
        // the heading, the strip and the footnote all answering to the
        // stack's name — and the strip unreachable under its own. That is
        // what it did until a performance scenario went looking for it.
        .accessibilityIdentifier("hike-photo-strip")
    }

    /// The line under the strip and the button.
    ///
    /// Four things to say, and which one is true is the fastest way for
    /// somebody to tell whether the button in front of them is going to be
    /// able to do anything.
    ///
    /// Told whether the route can be matched rather than asking: the question
    /// walks the whole route, and this runs on every pass a photo write
    /// causes. See ``PhotoMatchAvailability``.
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

    /// A tile draws a picture and nothing else, so its position in the walk is
    /// the only thing there is to say about it here.
    ///
    /// The *rest* of what there is to say — that this device has no file for
    /// it — is added by the tile, which is the only thing that knows: the
    /// answer costs a disk read and arrives after this body has run. Composed
    /// there rather than reported back up, because a tile telling its parent
    /// what it found would redraw the whole strip once per tile.
    ///
    /// **Takes the position rather than finding it.** It used to take the
    /// array and ask `firstIndex(of:)`, which is a linear scan comparing
    /// `@Model` objects — once per tile, so the strip cost a square of its own
    /// length every time this body ran, to recover a number `ForEach` was
    /// already holding. The same shape ``Hike/orderedPhotos`` carries its own
    /// warning about: real work behind something that reads like a field
    /// access.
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
                localized: "None of these has a place on the trail yet — pick a point on the graph first."
            )
        }
        return String(
            localized: "\(anchored) of \(count) have a place on the trail."
        )
    }
}

/// One square of the strip.
///
/// `.task(id:)` rather than `onAppear`: scrolling the strip reuses tiles, and
/// keying the load on the photo is what stops a recycled tile from showing the
/// previous photo's image until its own decode lands. It is also what cancels
/// a decode for a tile that scrolled away before it finished — and a load
/// cancelled either way writes nothing here, however far its decode had got;
/// see ``HikePhotoLoader/thumbnail(for:in:show:)``.
///
/// It draws three things rather than two, because there are three: the
/// picture, a placeholder for a decode that hasn't landed, and a photo this
/// device has no file for — the ordinary state of every photo on a hike that
/// was walked with another phone. That last one used to be the placeholder,
/// permanently, which is a broken tile rather than an answer.
struct HikePhotoThumbnail: View {
    let photo: HikePhoto
    let store: HikePhotoStore
    let size: CGFloat
    let cornerRadius: CGFloat
    /// What the button around this tile is called, before the tile has any
    /// idea whether it can draw the photo. See
    /// ``HikePhotoSection/label(for:at:among:)``.
    let label: String

    @State private var display = PhotoDisplay.loading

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
        .clipShape(.rect(cornerRadius: cornerRadius))
        .photoGallerySource(.hike(photo.id), image: picture, cornerRadius: cornerRadius)
        // The picture is the content and the button around it has no label of
        // its own, so this is where the whole name is spoken.
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .task(id: photo.id) {
            await HikePhotoLoader.thumbnail(for: photo, in: store) { display = $0 }
        }
    }

    /// The thumbnail, once there is one.
    private var picture: PhotoImage? {
        guard case .ready(let loaded) = display else { return nil }
        return loaded.image
    }

    /// A glyph on a flat fill, never a spinner: a thumbnail that is already on
    /// disk arrives within a frame or two, and a spinner that appears and
    /// vanishes reads as a glitch. Which glyph is the whole message — the
    /// generic one means "in a moment", and the other two mean this tile is
    /// never going to become a picture.
    private var placeholder: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: Self.symbol(for: display))
                    .foregroundStyle(.tertiary)
                    // The glyph is the tile's whole content and the tile is
                    // one element with one label, spoken below.
                    .accessibilityHidden(true)
            }
    }

    private static func symbol(for display: PhotoDisplay) -> String {
        switch display {
        case .loading, .ready:
            return "photo"
        case .unavailable(.notOnThisDevice):
            return "icloud.slash"
        case .unavailable(.notDownloaded):
            return "icloud.and.arrow.down"
        case .unavailable(.goneFromCommons):
            return "photo.badge.exclamationmark"
        case .unavailable(.unreadable):
            return "exclamationmark.triangle"
        case .unavailable(.placeOnly):
            return "mappin.and.ellipse"
        }
    }

    private var accessibilityLabel: String {
        switch display {
        case .loading, .ready:
            return label
        case .unavailable(.notOnThisDevice):
            return String(localized: "\(label), not on this device")
        case .unavailable(.notDownloaded):
            return String(localized: "\(label), not downloaded")
        case .unavailable(.goneFromCommons):
            return String(localized: "\(label), no longer on Wikimedia Commons")
        case .unavailable(.unreadable):
            return String(localized: "\(label), unavailable")
        case .unavailable(.placeOnly):
            return String(localized: "\(label), place only, no photo in the file")
        }
    }
}

extension Image {
    /// Bridges the platform image type the store decodes into, so a view never
    /// has to name `UIImage` and the two platforms stay one code path.
    init(photoImage: PhotoImage) {
        #if canImport(UIKit)
        self.init(uiImage: photoImage)
        #elseif canImport(AppKit)
        self.init(nsImage: photoImage)
        #endif
    }
}
