//
//  CommunityHikeView+Import.swift
//  OpenHikes
//
//  The button that saves the hike, and what saving it came to. What these read
//  and write is the visit's: see ``CommunityPreviewSession``.
//
//  A save can keep the route and miss some of its photographs. The screen then
//  stays up, because a retry copies from this visit's downloads. See
//  ``CommunityPhotoCopy``.
//

import Foundation
import SwiftUI

// MARK: - The button

extension CommunityHikeView {
    @ViewBuilder
    func importButton(_ detail: CommunityHikeDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                performImport(detail)
            } label: {
                HStack {
                    if session.isImporting {
                        ProgressView()
                    } else {
                        Image(systemName: importGlyph)
                    }
                    Text(importButtonTitle)
                }
                .frame(maxWidth: .infinity)
            }
            .prominentGlassButtonStyle()
            .disabled(session.isImporting)
            .accessibilityIdentifier("community-import-button")

            if let importFailure = session.importFailure {
                Text(importFailure.localizedDescription)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            if let photoCopy = session.photoCopy {
                missingPhotos(photoCopy, of: detail)
            } else if session.existingHike != nil {
                Text("This hike is already in your list.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 8)
    }

    /// The hike is saved and some of its photographs are not, and *Try Again*.
    /// Nothing else would tell the hiker.
    func missingPhotos(_ copy: CommunityPhotoCopy, of detail: CommunityHikeDetail) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(copy.failed.count) photos couldn’t be saved to this hike.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Try Again") {
                retryPhotos(of: detail)
            }
            .font(.footnote)
            .disabled(session.isImporting)
            .accessibilityIdentifier("community-import-retry-photos")
        }
    }

    /// One title for one action, wherever it is offered: the button under the
    /// page, the menu's first item and the toolbar's `+`.
    var importButtonTitle: String {
        if session.isImporting { return String(localized: "Adding…") }
        return session.existingHike == nil
            ? String(localized: "Add to My Hikes")
            : String(localized: "Open in My Hikes")
    }

    var importGlyph: String {
        session.existingHike == nil ? "square.and.arrow.down" : "checkmark"
    }
}

// MARK: - Saving

extension CommunityHikeView {
    /// Adds the hike, and holds the task that does it: the hiker can leave, or
    /// block this author, while the photographs are still being copied. See
    /// ``CommunityPreviewSession/end()``.
    func performImport(_ detail: CommunityHikeDetail) {
        // Already in the library, so this is *Open in My Hikes*.
        if let existingHike = session.existingHike {
            onImport(existingHike)
            return
        }
        session.isImporting = true
        session.importFailure = nil
        session.importTask = Task {
            let outcome = await CommunityImport.importHike(
                await withLatePhotographs(detail),
                into: context
            )
            session.isImporting = false
            switch outcome {
            case let .imported(hike, photos) where !photos.isComplete:
                // Saved, and short of photographs. This screen stays, because
                // it is the only one holding the files a retry needs.
                session.existingHike = hike
                session.photoCopy = photos
            case .imported(let hike, _), .alreadyImported(let hike):
                session.existingHike = hike
                // Blocked while this was running. The hike stays in the
                // library, because a block takes back no save, but it must not
                // open over the list the hiker was sent back to.
                guard !session.wasAuthorBlocked else { return }
                onImport(hike)
            case .refused(let failure):
                session.importFailure = failure
            }
        }
    }

    /// Copies the photographs the import missed onto the hike it saved. Reads
    /// the detail the import did, so every photograph is where
    /// ``CommunityPhotoCopy`` recorded it. Held in
    /// ``CommunityPreviewSession/importTask``, because it reads the downloads.
    func retryPhotos(of detail: CommunityHikeDetail) {
        guard let existingHike = session.existingHike, let previous = session.photoCopy else { return }
        session.isImporting = true
        session.importTask = Task {
            let copy = await CommunityImport.copyPhotos(
                of: await withLatePhotographs(detail),
                onto: existingHike,
                after: previous
            )
            session.isImporting = false
            session.photoCopy = copy.isComplete ? nil : copy
        }
    }

    /// `detail` once the contributed sets and the Commons photographs have had
    /// their chance to land. The page is up before they are, and a quick tap
    /// would save the hike without them.
    ///
    /// Then it reads the detail the **visit** ended up with, filtered: see
    /// ``visible(_:)``. A fetch that failed or found nothing changes nothing,
    /// so waiting is always safe. The heights are not waited for: see
    /// ``loadHeights(along:)``.
    func withLatePhotographs(_ detail: CommunityHikeDetail) async -> CommunityHikeDetail {
        await session.contributionsTask?.value
        await session.commonsTask?.value
        guard case .loaded(let latest) = session.phase else { return detail }
        return visible(latest)
    }
}
