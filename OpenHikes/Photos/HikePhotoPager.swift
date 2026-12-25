//
//  HikePhotoPager.swift
//  OpenHikes
//
//  The hiker's own photographs, one full-bleed page at a time. Shared by
//  ``HikePhotoViewer`` and ``CommunitySharePhotoViewer``, which differ only in
//  what they put around the pages.
//
//  A `ScrollView` and not a `TabView`, so that a swipe, the share form's step
//  buttons and the gallery's arrow keys all drive one `scrollPosition`.
//

import OpenHikesData
import SwiftUI

struct HikePhotoPager: View {
    let photos: [HikePhoto]
    /// The page the scroll view is resting on.
    @Binding var currentID: UUID?
    let store: HikePhotoStore
    /// See ``HikePhotoPage/onFileFound``.
    var onFileFound: (UUID, Bool) -> Void = { _, _ in /* nothing to remember */ }
    /// See ``HikePhotoPage/onRemove``.
    var onRemove: ((HikePhoto) -> Void)?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(photos) { photo in
                    HikePhotoPage(
                        photo: photo,
                        store: store,
                        onFileFound: { found in onFileFound(photo.id, found) },
                        onRemove: onRemove.map { remove in { remove(photo) } }
                    )
                    .containerRelativeFrame(.horizontal)
                    .id(photo.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.photoPages)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $currentID)
    }
}

/// A view of its own, so that paging redraws a page and not the bars, and a
/// decode is cancelled when its page is recycled.
struct HikePhotoPage: View {
    let photo: HikePhoto
    let store: HikePhotoStore
    /// Tells the viewer whether this photograph's file is on this device, which
    /// its *Share* is offered on. Answered by the load below, because
    /// ``HikePhotoStore`` refuses a file check on the main thread.
    var onFileFound: (Bool) -> Void
    /// Takes this photo's row out of the hike, where its file is not coming
    /// back. The viewer's to do and not this page's, because the paging has to
    /// move off a page in the pass that removes it — see
    /// ``PhotoViewerDeletion``.
    ///
    /// `nil` on the share form, which does not own the photographs it shows.
    var onRemove: (() -> Void)?
    @Environment(\.photoGallery) private var gallery

    @State private var display = PhotoDisplay.loading
    /// Bumped by *Try Again*, which is offered where the file may be back: one
    /// still arriving from a restore, or a Commons copy that could not be
    /// downloaded just now.
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let picture {
                PhotoZoomPage(source: .hike(photo.id), image: picture, label: Self.label(for: photo))
            } else if case .unavailable(let reason) = display {
                HikePhotoNotice(reason: reason, onRetry: { attempt += 1 }, onRemove: onRemove)
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .accessibilityElement()
                    .accessibilityLabel(Self.label(for: photo))
                    .photoGalleryPlaceholder()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: Attempt(photo: photo.id, count: attempt)) {
            display = .loading
            // Nothing is reported while the load is in flight: the lazy stack
            // brings a page in again as a swipe lands on it, and a *no* here
            // would take *Share* off the bar for a frame. The viewer keeps the
            // answers by photograph, so no page inherits another's.
            //
            // The picture and the word about the file go through one hand-off,
            // so a load this page has moved on from writes neither.
            showUnlessCancelled(await HikePhotoLoader.display(for: photo, in: store)) { answer in
                display = answer
                onFileFound(Self.hasFile(answer))
            }
            await fillPlaceholders()
        }
    }

    /// Gives this photograph to the places that draw a placeholder for it, if
    /// its file is here now. Asked of the disk rather than of this page's
    /// answer, which a page closed or swiped past never gets: its download goes
    /// on without it.
    private func fillPlaceholders() async {
        let source = PhotoGallerySource.hike(photo.id)
        guard let sources = gallery?.sources,
              !sources.placeholders(for: source).isEmpty,
              let found = await HikePhotoLoader.storedThumbnail(for: photo, in: store)
        else { return }
        for place in sources.placeholders(for: source) { place.onPictureFound?(found.image) }
    }

    /// While it is decoded, the thumbnail its tile already has, which is the
    /// picture that flew there.
    private var picture: PhotoImage? {
        switch display {
        case .ready(let loaded): loaded.image
        case .loading: gallery?.sources.image(for: .hike(photo.id))
        case .unavailable: nil
        }
    }

    /// Whether there is a file on this device behind the row. An unreadable one
    /// counts: the share sheet copies it without decoding it, and the hiker may
    /// have somewhere to recover it.
    private static func hasFile(_ display: PhotoDisplay) -> Bool {
        switch display {
        case .ready, .unavailable(.unreadable): true
        case .unavailable(.notOnThisDevice), .unavailable(.notDownloaded), .unavailable(.goneFromCommons): false
        case .loading, .unavailable(.placeOnly): false
        }
    }

    private struct Attempt: Hashable {
        let photo: UUID
        let count: Int
    }

    /// VoiceOver cannot describe a photograph, so it gets what the app knows.
    private static func label(for photo: HikePhoto) -> String {
        let taken = HikeFormat.timestamp(photo.capturedAt)
        return photo.isAnchored
            ? String(localized: "Photo taken \(taken), pinned to the trail")
            : String(localized: "Photo taken \(taken)")
    }
}

extension ScrollTargetBehavior where Self == ViewAlignedScrollTargetBehavior {
    /// One photograph per swipe, snapped to the page's own frame.
    ///
    /// Not `.paging`, which steps by a size of its own reckoning. In landscape
    /// on an iPhone 18 Pro the safe-area insets make a `containerRelativeFrame`
    /// page 750 points wide and `.paging` stepped 781, so each swipe landed 31
    /// points further off its page.
    static var photoPages: Self { .viewAligned(limitBehavior: .alwaysByOne) }
}
