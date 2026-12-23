//
//  TrailPlacePhotoHeader.swift
//  OpenHikes
//
//  The photograph at the head of a card about one: the maker's place card
//  (``TrailDraftPhotos``) and the *Community* tab's photograph screen
//  (``CommonsPhotoView``). A tap opens it full screen, and the two page
//  through different answers, so the tap is the caller's.
//
//  The credit sits on the picture, because the license is owed wherever it is
//  shown (``PhotoLicenseCredit``).
//

import OpenHikesData
import SwiftUI

struct TrailPlacePhotoHeader: View {
    let photo: CommonsPhoto
    var accessibilityIdentifier = "trail-place-photo"
    /// Opens the photograph full screen, wherever the caller keeps it.
    let onOpen: () -> Void

    @State private var image: PhotoImage?

    private static let height: CGFloat = 180
    private static let cornerRadius: CGFloat = 12
    /// The card is a phone's width at most, and the picture is drawn at three
    /// times its points.
    private static let maxPixelSize = 1200

    var body: some View {
        Button(action: onOpen) {
            Color(.secondarySystemFill)
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
                .overlay {
                    if let image {
                        Image(photoImage: image).resizable().scaledToFill().accessibilityHidden(true)
                    } else {
                        ProgressView()
                    }
                }
                .photoTileClip(cornerRadius: Self.cornerRadius)
                .photoGallerySource(.file(photo.fileURL), image: image, cornerRadius: Self.cornerRadius)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PhotoLicenseCredit.line(author: photo.credit.author, license: photo.credit.license))
        .accessibilityHint("Opens the photo full screen")
        .accessibilityIdentifier(accessibilityIdentifier)
        // Beside the button and not inside it, so that a tap on the credit
        // opens its menu and not the viewer.
        .overlay(alignment: .bottomLeading) {
            PhotoLicenseCredit(author: photo.credit.author, license: photo.credit.license)
                // White over a photograph, and not the maker's accent, which is
                // green on a meadow.
                .tint(.white)
                .padding(8)
        }
        // Keyed by the file, so that a card handed another place's photograph
        // never shows the last one's, neither while the new one decodes nor
        // after.
        .task(id: photo.fileURL) {
            image = nil
            await CommunityPhotoTile.decode(photo.fileURL, maxPixelSize: Self.maxPixelSize) { image = $0 }
        }
    }
}

/// The maker's card's photograph, which opens the gallery over the card.
struct TrailDraftPhotoHeader: View {
    let photo: CommonsPhoto
    /// Every photograph the full-screen viewer pages through. Read when the
    /// viewer opens, so that a search landing behind the card does not redraw
    /// it.
    let found: () -> [CommonsPhoto]
    let mapController: MapController

    @Environment(\.photoGallery) private var gallery

    var body: some View {
        TrailPlacePhotoHeader(photo: photo) {
            gallery?.open(at: .file(photo.fileURL)) {
                CommonsPhotoGallery(photos: found(), opening: photo, mapController: mapController)
            }
        }
    }
}
