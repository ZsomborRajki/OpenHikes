//
//  CommunityReviewPhotoStrip.swift
//  OpenHikes
//
//  The strip of photographs a reviewer decides about, on either review screen.
//
//  A tap strikes one off, and nothing leaves the submission until Publish. The
//  ones struck off stay in the strip, faded, because the tile is its own undo.
//

import Algorithms
import Foundation
import SwiftUI

struct CommunityReviewPhotoStrip<Subject: CommunityReviewSubject>: View {
    let subject: Subject
    /// The screen's state, read for the removals and the counts.
    let decisions: CommunityReviewDecisions<Subject>
    /// What to say when every photograph has been struck off, or `nil` for a
    /// hike, which can be published without any.
    var emptiedMessage: LocalizedStringKey?
    /// What to say when nothing arrived at all.
    let emptyMessage: LocalizedStringKey
    /// Tells the map what the strip now shows.
    let showOnMap: (Subject) -> Void

    var body: some View {
        Section {
            if subject.photoFileURLs.isEmpty {
                Text(emptyMessage)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("review-photos-empty")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    // Lazy, because these are the largest tiles in the app: an
                    // eager stack would decode all of a submission's
                    // ``CommunityPublisher/maximumPhotos`` at once, for a row
                    // that shows two.
                    LazyHStack(spacing: 12) {
                        ForEach(subject.photoFileURLs.indexed(), id: \.index) { index, url in
                            tile(at: index, url: url, removable: subject.hasEveryPhoto)
                        }
                    }
                }
                .accessibilityIdentifier("review-photos")
            }
        } header: {
            // Two numbers only once they differ.
            Text(
                decisions.removedPhotos.isEmpty
                    ? String(localized: "Photos (\(subject.photoFileURLs.count))")
                    : String(localized: "Photos (\(decisions.keptPhotoCount) of \(subject.photoFileURLs.count))")
            )
        } footer: {
            footer
        }
    }

    private func tile(at index: Int, url: URL, removable: Bool) -> some View {
        let isRemoved = decisions.removedPhotos.contains(index)
        return CommunityPhotoTile(url: url, size: Metrics.photoTileSize)
            .opacity(isRemoved ? Metrics.removedTileOpacity : 1)
            .overlay(alignment: .topTrailing) {
                if removable {
                    Button {
                        decisions.toggleRemoval(of: index, thenShowing: showOnMap)
                    } label: {
                        Image(
                            systemName: isRemoved
                                ? "arrow.uturn.backward.circle.fill"
                                : "xmark.circle.fill"
                        )
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(
                            isRemoved ? Color.onAccent : Color.white,
                            isRemoved ? Color.accentColor : Color.red
                        )
                    }
                    // `.borderless`, because a `Form` row with a single plain
                    // button hands the whole row's taps to it.
                    .buttonStyle(.borderless)
                    .padding(8)
                    .disabled(decisions.isDeciding)
                    .accessibilityLabel(
                        isRemoved
                            ? Text("Keep photo \(index + 1)")
                            : Text("Leave photo \(index + 1) out")
                    )
                    .accessibilityIdentifier(
                        isRemoved ? "review-photo-restore" : "review-photo-remove"
                    )
                }
            }
    }

    /// What the strip needs saying about it, in the order it matters.
    @ViewBuilder private var footer: some View {
        // A set with nothing in it cannot be published, and a hike can.
        if !subject.hasEveryPhoto, emptiedMessage == nil || !subject.photoFileURLs.isEmpty {
            // Removal is withheld: publishing rebuilds the record from the
            // copies on this device, so it would delete the missing photograph
            // too (``CommunityReviewSubject/hasEveryPhoto``).
            Text(
                CommunityReviewPhotoWording.incompleteDownload(
                    missing: subject.photosOnRecord - subject.photoFileURLs.count
                )
            )
            .accessibilityIdentifier("review-photos-incomplete")
        } else if decisions.removedPhotos.isEmpty {
            Text("Leave out any photo that shouldn’t be published. The rest still go.")
        } else if decisions.keptPhotoCount == 0, let emptiedMessage {
            Text(emptiedMessage)
                .accessibilityIdentifier("review-photos-emptied")
        } else {
            // This cannot be undone, and the strip above still shows the
            // pictures.
            Text(CommunityReviewPhotoWording.removalWarning(count: decisions.removedPhotos.count))
                .accessibilityIdentifier("review-photos-removed")
        }
    }
}

/// An enum, because the strip is generic, and a generic type cannot hold a
/// stored static property.
private enum Metrics {
    /// Big enough to judge a photograph by.
    static let photoTileSize: CGFloat = 220
    /// How faint a photograph goes once it has been struck off. Still legible,
    /// so that a reviewer can see which one to put back.
    static let removedTileOpacity: Double = 0.3
}
