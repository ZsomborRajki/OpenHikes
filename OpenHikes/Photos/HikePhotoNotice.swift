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

    /// The words, with their buttons right under them. At its own height,
    /// because a `ContentUnavailableView` takes all there is and would put the
    /// buttons at the foot of the screen. The buttons are siblings rather than
    /// `actions:`, so this one's identifier does not replace theirs.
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
    /// not carry the photograph. Nothing to press: there is no file anywhere to
    /// ask for, and the row is still worth its pin on the map.
    private var placeOnly: some View {
        ContentUnavailableView {
            Label("No Photo in the File", systemImage: reason.symbolName)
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

    /// A photo whose file is not here and is not coming — see
    /// ``PhotoUnavailability/notOnThisDevice``.
    ///
    /// Nothing to press, on purpose. Nothing is fetching the file, so *Try
    /// Again* would be a placebo, and *Remove Photo* would take the row out of
    /// the hike on *every* device, including the one whose copy is fine. The
    /// toolbar's trash is there for somebody who means that.
    private var notOnThisDevice: some View {
        ContentUnavailableView {
            Label("Not on This Device", systemImage: reason.symbolName)
        } description: {
            Text("This photo is on the device it was added on. Only where and when it was taken syncs.")
        }
        .accessibilityIdentifier("photo-not-on-this-device")
    }

    /// A copy of a Wikimedia Commons photograph that could not be downloaded
    /// just now. *Try Again*, because Commons still has it, and no removal,
    /// because nothing is wrong with the row.
    private var notDownloaded: some View {
        ContentUnavailableView {
            Label("Not Downloaded", systemImage: reason.symbolName)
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
    /// The removal, and nothing to retry. The credit stays under it.
    private var goneFromCommons: some View {
        ContentUnavailableView {
            Label("No Longer on Wikimedia Commons", systemImage: reason.symbolName)
        } description: {
            Text("Wikimedia Commons no longer offers this photo, so it can’t be downloaded again.")
        }
        .accessibilityIdentifier("photo-gone-from-commons")
    }

    /// A file that is here and could not be read. Both ways out, because the
    /// file may yet be readable, and when it never will be the row is the thing
    /// to remove.
    private var unreadable: some View {
        ContentUnavailableView {
            Label("Photo Unavailable", systemImage: reason.symbolName)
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
