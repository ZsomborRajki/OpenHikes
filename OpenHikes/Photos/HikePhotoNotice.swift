//
//  HikePhotoNotice.swift
//  OpenHikes
//
//  What a gallery's page says where a photograph cannot be drawn: which thing
//  happened to it, and what can be done about that, if anything. A photo the
//  hike still lists and the disk cannot produce comes here as one of
//  ``PhotoUnavailability``'s cases — see ``HikePhotoPage``.
//
//  It stands in the middle of the part of the page no bar covers. A
//  photograph goes under the full-screen gallery's bars, which are translucent
//  for it; words and buttons under the caption could be neither read nor
//  pressed. See `photoGalleryBars`.
//

import OpenHikesData
import SwiftUI

struct HikePhotoNotice: View {
    let reason: PhotoUnavailability
    /// Asks for the file again.
    let onRetry: () -> Void
    /// Takes the photograph out of the hike, or `nil` where the gallery has no
    /// business doing that — see ``HikePhotoPage/onRemove``.
    let onRemove: (() -> Void)?

    @Environment(\.photoGalleryBars) private var bars

    private static let spacing: CGFloat = 16

    var body: some View {
        // Scrolled only where large type has left no room for it.
        ViewThatFits(in: .vertical) {
            notice
            ScrollView { notice }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(bars)
        .photoGalleryPlaceholder()
        // The backdrop is black whatever the device is set to, so this subtree
        // has to be told which scheme it is being read against — the same
        // thing the gallery's own window is told, and for the same reason:
        // without it the title and the description are black on black.
        .environment(\.colorScheme, .dark)
    }

    /// The words, with their buttons right under them. At its own height: a
    /// `ContentUnavailableView` takes all there is, which put the buttons at
    /// the foot of the screen.
    ///
    /// The buttons are siblings rather than `actions:` for the reason
    /// `DiscoveryEmptyState` keeps them there: SwiftUI pushes a container's
    /// identifier onto every descendant, so a button inside this one would
    /// answer to this name instead of its own.
    private var notice: some View {
        VStack(spacing: Self.spacing) {
            words
                .fixedSize(horizontal: false, vertical: true)
            buttons
        }
    }

    @ViewBuilder private var words: some View {
        switch reason {
        case .notOnThisDevice: notOnThisDevice
        case .notDownloaded: notDownloaded
        case .goneFromCommons: goneFromCommons
        case .unreadable: unreadable
        case .placeOnly: placeOnly
        }
    }

    @ViewBuilder private var buttons: some View {
        switch reason {
        case .notDownloaded:
            retryButton
        case .goneFromCommons:
            removeButton
        case .unreadable:
            HStack(spacing: Self.spacing) {
                retryButton
                removeButton
            }
        case .notOnThisDevice, .placeOnly:
            EmptyView()
        }
    }

    private var retryButton: some View {
        Button("Try Again", action: onRetry)
            .glassButtonStyle()
            .accessibilityIdentifier("photo-retry-button")
    }

    @ViewBuilder private var removeButton: some View {
        if let onRemove {
            Button("Remove Photo", role: .destructive, action: onRemove)
                .glassButtonStyle()
                .accessibilityIdentifier("photo-remove-button")
        }
    }

    /// A place a photograph was taken, read out of an imported file that could
    /// not carry the photograph.
    ///
    /// Nothing to press, and for a firmer reason than ``notOnThisDevice`` has.
    /// That state withholds the removal because some *other* device has the
    /// picture; here there is no picture anywhere, so "Try Again" would retry
    /// a read of a file that was never written. What the row is worth is on
    /// the map, where it is a pin on the trail, and saying so is the whole job
    /// of this page.
    private var placeOnly: some View {
        ContentUnavailableView {
            Label("No Photo in the File", systemImage: "mappin.and.ellipse")
        } description: {
            Text(
                """
                This came from a GPX file, which records where a photo was taken \
                but not the photo itself. Its place is on the map.
                """
            )
        }
        .accessibilityIdentifier("photo-place-only")
    }

    /// A photo whose file is not here and is not coming.
    ///
    /// Nothing to press, on purpose. "Try Again" would be a placebo — photo
    /// files do not travel between devices and nothing is fetching this one,
    /// which is a decision rather than an omission; see *Settled decisions* in
    /// the repository instructions. And the removal the other state offers
    /// would take the row out of the hike on *every* device, including the one
    /// whose copy of the picture is perfectly fine. The toolbar's trash is
    /// still there for somebody who means exactly that; it is not what this
    /// page suggests they meant.
    private var notOnThisDevice: some View {
        ContentUnavailableView {
            Label("Not on This Device", systemImage: "icloud.slash")
        } description: {
            Text("This photo is on the device it was added on. Only where and when it was taken syncs.")
        }
        .accessibilityIdentifier("photo-not-on-this-device")
    }

    /// A copy of a Wikimedia Commons photograph whose file is not here yet:
    /// the download it was just asked for did not arrive.
    ///
    /// *Try Again*, which ``notOnThisDevice`` withholds, because here it is no
    /// placebo: the picture is on Commons and comes down the moment it can be
    /// reached. No removal, because nothing is wrong with the row.
    private var notDownloaded: some View {
        ContentUnavailableView {
            Label("Not Downloaded", systemImage: "icloud.and.arrow.down")
        } description: {
            Text(
                """
                This photo comes from Wikimedia Commons and couldn’t be downloaded just now. \
                Check your connection and try again.
                """
            )
        }
        .accessibilityIdentifier("photo-not-downloaded")
    }

    /// A copy of a Wikimedia Commons photograph that Commons no longer offers.
    ///
    /// The removal, and nothing to retry: no device will be able to fetch
    /// the picture again, so the row is what is left to decide about. The
    /// credit stays under it, with its link to the page on Commons.
    private var goneFromCommons: some View {
        ContentUnavailableView {
            Label("No Longer on Wikimedia Commons", systemImage: "photo.badge.exclamationmark")
        } description: {
            Text("Wikimedia Commons no longer offers this photo, so it can’t be downloaded again.")
        }
        .accessibilityIdentifier("photo-gone-from-commons")
    }

    /// A file that is here and could not be read.
    ///
    /// Both ways out are here because neither one is always right. The file
    /// may yet be readable — bytes still arriving from a restore, a volume
    /// that wasn't mounted — so the load can be asked for again; and when it
    /// never will be, the row claiming it is the thing to remove. That exit is
    /// what this state had none of, since it was indistinguishable from a load
    /// in progress and the toolbar's own delete was the only thing that could
    /// end it.
    private var unreadable: some View {
        ContentUnavailableView {
            Label("Photo Unavailable", systemImage: "exclamationmark.triangle")
        } description: {
            Text(
                """
                The file behind this photo is here but couldn\u{2019}t be read.
                """
            )
        }
        .accessibilityIdentifier("photo-unavailable")
    }
}
