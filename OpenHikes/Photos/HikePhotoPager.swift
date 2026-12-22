//
//  HikePhotoPager.swift
//  OpenHikes
//
//  The hiker's own photographs, one full-bleed page at a time.
//
//  The half of a photo gallery that does not depend on why it was opened.
//  ``HikePhotoViewer`` pages through a hike's photographs to look at, delete
//  and share them; ``CommunitySharePhotoViewer`` pages through the same
//  photographs to decide which of them go public. What each one puts *around*
//  the pages differs — that is the whole of what those two screens are — and
//  what the pages themselves do must not: the decode, what a page says when
//  its file cannot be drawn, and the paging. Two copies of that is how one
//  gallery ends up with a spinner that never resolves while the other says
//  *Not on This Device*.
//
//  Paging is a horizontally paged `ScrollView` rather than a `TabView`, so a
//  swipe drives the same `scrollPosition` as the share form's step buttons
//  and the full-screen gallery's arrow keys, and they cannot disagree about
//  which photo is showing. Snapped to the pages themselves rather than by
//  `.paging` — see ``ScrollTargetBehavior/photoPages``.
//

import OpenHikesData
import SwiftUI

/// The paged photographs, with the page on screen bound to the caller.
struct HikePhotoPager: View {
    let photos: [HikePhoto]
    /// The page the scroll view is resting on. Owned by the gallery, which
    /// steps it and titles itself from it.
    @Binding var currentID: UUID?
    let store: HikePhotoStore
    /// Told what each page's load found out about its file — see
    /// ``HikePhotoPage/onFileFound``.
    var onFileFound: (UUID, Bool) -> Void = { _, _ in /* nothing to remember */ }
    /// Takes a photograph out of the hike, or `nil` where the gallery has no
    /// business doing that — see ``HikePhotoPage/onRemove``.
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

/// One full-bleed page.
///
/// Separate from the viewer so paging redraws a page rather than the bars
/// with it — and so the `.task(id:)` that decodes belongs to the page that
/// needs it and is cancelled when that page is recycled.
struct HikePhotoPage: View {
    let photo: HikePhoto
    let store: HikePhotoStore
    /// Tells the viewer whether this photograph's file is on this device,
    /// which is what its *Share* is offered on.
    ///
    /// Answered from here because the load below already answers it, and a
    /// second look at the disk would be both a duplicate and a main-thread
    /// file check that ``HikePhotoStore`` refuses. The mapping is
    /// ``Self/hasFile(_:)``.
    var onFileFound: (Bool) -> Void
    /// Takes this photo's row out of the hike, for the case where its file is
    /// not coming back.
    ///
    /// Handed down rather than done here so it goes through the viewer's own
    /// `delete(_:)`, which moves the paging off this page in the same pass —
    /// a page that removes itself while the scroll view is resting on it
    /// leaves `scrollPosition` pointing at an id that no longer exists — and
    /// keeps it here when the store refuses. See ``PhotoViewerDeletion``.
    ///
    /// `nil` on a gallery that does not own the photographs it is showing —
    /// the share form's, where the question is which pictures go and a
    /// deletion would be an answer to a different one. The unreadable page
    /// then offers *Try Again* alone.
    var onRemove: (() -> Void)?
    @Environment(\.photoGallery) private var gallery

    @State private var display = PhotoDisplay.loading
    /// Bumped by "Try Again", and part of the load's identity below.
    ///
    /// Retry is worth offering rather than being a placebo: an unreadable file
    /// is often a temporary condition — a photo whose bytes haven't finished
    /// coming down from a restore, a volume that wasn't mounted — and the
    /// alternative to a button is leaving the screen and coming back. So is a
    /// Commons copy that could not be downloaded just now. Nothing is on its
    /// way to a device that simply never had the file, so that page offers no
    /// retry.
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
            // Nothing is reported while the load is in flight. The viewer
            // keeps answers by photograph, so a page recycled onto this one
            // inherits no other page's, and what it holds for this one an
            // earlier load of the same file found. Reporting *no* here took
            // that back every time the lazy stack brought a page in again,
            // which is as a swipe lands on it: *Share* left the bar for a
            // frame, and with the bar's trailing buttons that much narrower
            // the title jumped to its middle and back.
            // Both halves of the answer go through the loader's hand-off, so
            // a load this page has moved on from — overtaken by a retry, or
            // by the page scrolling away — writes neither the picture nor
            // the word about the file over the newer load's.
            await HikePhotoLoader.display(for: photo, in: store) { answer in
                display = answer
                onFileFound(Self.hasFile(answer))
            }
        }
    }

    /// The photograph, or while it is decoded the thumbnail its tile already
    /// has of it: the picture a gallery opens on is the one that flew there.
    private var picture: PhotoImage? {
        switch display {
        case .ready(let loaded): loaded.image
        case .loading: gallery?.sources.image(for: .hike(photo.id))
        case .unavailable: nil
        }
    }

    /// Whether `display` means there is a file on this device behind the row.
    ///
    /// ``PhotoUnavailability/unreadable`` counts, and deliberately: the file is
    /// there, the share sheet copies it without decoding it, and the hiker
    /// sending their own damaged file somewhere it may still be recoverable is
    /// a reasonable thing to let them do. The other states have no file at
    /// all — on another device, still on Wikimedia Commons, or never a
    /// photograph — and nothing to hand over.
    private static func hasFile(_ display: PhotoDisplay) -> Bool {
        switch display {
        case .ready, .unavailable(.unreadable): true
        case .unavailable(.notOnThisDevice), .unavailable(.notDownloaded), .unavailable(.goneFromCommons): false
        case .loading, .unavailable(.placeOnly): false
        }
    }

    /// What a page's load is keyed on: the photo, and how many times the user
    /// has asked for it again.
    ///
    /// `.task(id:)` restarts on any change to this, which is what makes retry
    /// a bump of one integer rather than a second path into the loader.
    private struct Attempt: Hashable {
        let photo: UUID
        let count: Int
    }

    /// VoiceOver cannot describe a photograph, so it gets what the app does
    /// know about it: when it was taken, and whether it has a place on the
    /// trail.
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
    /// Not `.paging`, which steps by a page size of its own reckoning rather
    /// than by the pages' width — and in landscape the two disagree. There the
    /// scroll view spans the 874-point window with the 62-point safe-area
    /// insets as content insets, so a `containerRelativeFrame` page is 750
    /// points wide, and `.paging` stepped 781: measured on an iPhone 18 Pro,
    /// each swipe landed 31 points further left than the last, until the
    /// clamp at the end of the content put the final page back in the middle.
    /// Portrait has no side insets, which is why it never showed there.
    /// View-aligned snapping asks the pages where they are, so no inset can
    /// put the two out of step.
    static var photoPages: Self { .viewAligned(limitBehavior: .alwaysByOne) }
}
