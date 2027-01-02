//
//  HikePhotoViewer.swift
//  OpenHikes
//
//  The hiker's own photographs, full screen, opened by ``PhotoGallery``. The
//  pages are ``HikePhotoPager``'s and the bars ``PhotoGalleryScreen``'s.
//
//  *Show on map* puts the gallery away, frames the photograph's spot, opens its
//  pin and drops the sheet to the middle detent. The callout is the way back
//  in.
//
//  A page that cannot be drawn says which thing happened, and offers only what
//  can help — see ``PhotoDisplay`` and ``HikePhotoNotice``. *Share* is held to
//  the same rule: only a page with a file behind it offers it — see
//  ``shareablePhotos``.
//

import CoreLocation
import OpenHikesData
import SwiftUI

struct HikePhotoViewer: View {
    let hike: Hike
    /// The photo the gallery strip was tapped on. Only the initial position.
    let startID: UUID
    var highlight: RouteHighlight
    var mapController: MapController
    /// The sheet under the gallery, lowered by *Show on map*.
    var presentation: SheetPresentation?
    /// The pins on the map, the photograph's own opened by *Show on map*.
    var photoPins: PhotoMapPinController?
    var store: HikePhotoStore = .shared

    @Environment(\.photoGallery) private var gallery

    /// The page on screen, as the scroll view reports it and as the bars
    /// describe it — see ``PhotoPagePosition``.
    @State private var page = PhotoPagePosition<UUID>()
    @State private var didRestoreStart = false
    /// Up while the trash button is waiting for an answer. The delete reaches
    /// every synced device, even from one that has no file.
    @State private var showDeleteConfirmation = false
    /// Up when the store refused that Delete, over the photograph, so deleting
    /// again is the retry.
    @State private var isShowingDeletionRefusal = false

    /// The photographs whose files are on this device, which *Share* is offered
    /// on. `ShareLink` reaches the file only once the hiker has chosen who to
    /// send it to, when the only thing left is to throw
    /// ``HikePhotoFile/NotOnThisDevice``.
    ///
    /// Filled from the pages' own loads, because
    /// ``HikePhotoStore/hasImage(for:)`` must be off the main thread, and a
    /// toolbar's condition is not.
    @State private var shareablePhotos: Set<UUID> = []

    var body: some View {
        let photos = hike.orderedPhotos
        let currentID = page.current(opening: startID)
        let currentIndex = photos.firstIndex { $0.id == currentID }
        let current = currentIndex.map { photos[$0] }
        return PhotoGalleryScreen(
            title: title(photos, currentIndex: currentIndex),
            caption: current.map { PhotoGalleryCaption.photo($0, of: hike.displayTitle) },
            identifier: "photo-viewer"
        ) {
            pages(photos)
        } actions: {
            toolbarContent(current, position: currentIndex.map { $0 + 1 })
        }
        .onAppear {
            // A scroll position assigned before the scroll view exists is
            // ignored, so the opening photo is set on the first appearance, and
            // never again: a re-entry after a delete keeps what the hiker was
            // looking at.
            guard !didRestoreStart else { return }
            didRestoreStart = true
            page.reported = photos.contains { $0.id == startID } ? startID : photos.first?.id
        }
        .onChange(of: page.reported) { _, id in
            // A scroll view may report `nil` while its host is being removed.
            guard let id else { return }
            gallery?.turn(to: .hike(id))
        }
        .onChange(of: gallery?.step) { _, request in
            guard let request else { return }
            step(by: request.offset, in: photos)
        }
        .onChange(of: photos.map(\.id)) { before, now in
            let shown = page.current(opening: startID)
            page.reported = PhotoViewerDeletion.page(leaving: shown, of: before, for: now)
            // The question was about the photograph that went.
            if page.reported != shown { showDeleteConfirmation = false }
        }
        // A viewer with nothing left to view is a dead end.
        .onChange(of: photos.isEmpty) { _, isEmpty in
            if isEmpty { gallery?.close(.withItsPhotograph) }
        }
        .confirmationDialog(
            "Delete this photo?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible,
            presenting: current
        ) { photo in
            Button("Delete Photo", role: .destructive) { delete(photo) }
            Button("Cancel", role: .cancel) { /* intentionally empty */ }
        } message: { _ in
            Text(
                """
                The photo is removed from this hike on all your synced devices. \
                Any copy in OpenHikes on this device is deleted for good.
                """
            )
        }
        .photoDeletionRefusalAlert(isPresented: $isShowingDeletionRefusal)
    }

    // MARK: - Pages

    private func pages(_ photos: [HikePhoto]) -> some View {
        HikePhotoPager(
            photos: photos,
            currentID: $page.reported,
            store: store,
            onFileFound: { id, found in noteFile(for: id, found: found) },
            onRemove: { delete($0) }
        )
    }

    // MARK: - Controls

    @ToolbarContentBuilder
    private func toolbarContent(
        _ current: HikePhoto?,
        position: Int?
    ) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let current, let coordinate = current.coordinate {
                ShowPhotoSpotButton(identifier: "photo-show-on-map-button") {
                    highlight.move(to: coordinate)
                    mapController.showPhotoSpot(coordinate)
                    photoPins?.select(current.id)
                    presentation?.makeRoomForTheMap()
                }
            }
        }
        // Absent rather than disabled on a page with no file behind it: a
        // disabled button says *not now* about something that is never going to
        // be available here. See ``shareablePhotos``.
        ToolbarItem(placement: .topBarTrailing) {
            if let current, let position, shareablePhotos.contains(current.id) {
                SharePhotoButton(
                    photo: current,
                    hikeTitle: hike.displayTitle,
                    position: position,
                    store: store
                )
            }
        }
        // Split rather than one group, so *Delete* is not a fingertip from a
        // harmless button in one glass capsule. See ``GlassToolbarSpacer``.
        GlassToolbarSpacer(placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            if current != nil {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete photo")
                .accessibilityIdentifier("photo-delete-button")
            }
        }
    }

    // MARK: - Titles

    private func title(_ photos: [HikePhoto], currentIndex: Int?) -> String {
        guard let index = currentIndex else { return String(localized: "Photo") }
        return String(localized: "\(index + 1) of \(photos.count)")
    }

    // MARK: - Actions

    /// The index `offset` steps away, or `nil` at either end.
    private func destination(from index: Int?, by offset: Int, in photos: [HikePhoto]) -> Int? {
        guard let index else { return nil }
        let target = index + offset
        return photos.indices.contains(target) ? target : nil
    }

    /// From the page as it is now, which a swipe still settling can have turned
    /// since the body read it.
    private func step(by offset: Int, in photos: [HikePhoto]) {
        let currentID = page.current(opening: startID)
        let currentIndex = photos.firstIndex { $0.id == currentID }
        guard let target = destination(from: currentIndex, by: offset, in: photos) else { return }
        withAnimation { page.reported = photos[target].id }
    }

    /// Remembers what a page's load found out about its file. By identifier,
    /// because pages are recycled.
    private func noteFile(for id: UUID, found: Bool) {
        if found {
            shareablePhotos.insert(id)
        } else {
            shareablePhotos.remove(id)
        }
    }

    /// Takes the photograph out of the hike, and moves the gallery to where the
    /// answer leaves it — see ``PhotoViewerDeletion``. Among the photographs as
    /// they are at the tap: sync can take one away while the question is up.
    private func delete(_ photo: HikePhoto) {
        guard let deletion = PhotoViewerDeletion.delete(
            photo,
            from: hike,
            among: hike.orderedPhotos,
            store: store,
            save: PhotoViewerDeletion.save
        ) else { return }
        page.reported = deletion.page
        if deletion.isRefused { isShowingDeletionRefusal = true }
    }
}

/// Hands the photograph itself to the share sheet: the stored file, named after
/// the hike and the page — see ``HikePhotoFile``.
private struct SharePhotoButton: View {
    let photo: HikePhoto
    let hikeTitle: String
    let position: Int
    let store: HikePhotoStore

    var body: some View {
        ShareLink(
            item: HikePhotoFile(
                source: store.url(for: photo),
                suggestedName: GPXExport.photoFileName(
                    hikeTitle: hikeTitle,
                    position: position,
                    pathExtension: store.url(for: photo).pathExtension
                ),
                credit: CommonsPhotoCredit(photo)
            ),
            message: attribution,
            preview: SharePreview(
                // What the viewer's own title says.
                String(localized: "Photo \(position)"),
                icon: Image(systemName: "photo")
            )
        ) {
            Image(systemName: "square.and.arrow.up")
        }
        .accessibilityLabel("Share photo")
        .accessibilityIdentifier("photo-share-button")
    }

    /// The credit a copy of a Wikimedia Commons photograph goes out with, and
    /// `nil` for every other photograph. Its license asks for one wherever the
    /// picture is passed on. The file carries it in its metadata too — see
    /// ``HikePhotoFile``.
    private var attribution: Text? {
        CommonsPhotoCredit(photo).map { Text(verbatim: $0.notice) }
    }
}
