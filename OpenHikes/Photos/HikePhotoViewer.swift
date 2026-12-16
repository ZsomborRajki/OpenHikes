//
//  HikePhotoViewer.swift
//  OpenHikes
//
//  The hiker's own photographs, full screen, with a way to the next and the
//  previous one.
//
//  Opened over everything by ``PhotoGallery``, out of the tile or the map pin
//  that was touched, and put away back into it. The pages are
//  ``HikePhotoPager``, which the share form's gallery pages through as well,
//  and the bars around them are ``PhotoGalleryScreen``'s.
//
//  *Show on map* puts the gallery away. It frames the photograph's spot, opens
//  its pin and drops the sheet to the middle detent, over the screen the
//  photograph was opened from. That screen pins its photographs on the map,
//  and the one asked for where the gallery turned past them — a place's pages
//  through the whole hike. The callout is the way back in.
//
//  A page that cannot be drawn says so, and says which thing happened. The
//  store answers "not decoded yet" and "there is no file" with the same `nil`,
//  and a viewer that renders a spinner for both turns a missing photo into a
//  screen that never resolves; ``PhotoDisplay`` is what separates them.
//
//  The two failures are not the same news either. A file that is here and
//  unreadable may be readable in a moment, so that page offers to ask again or
//  to take the row that claims the file out of the hike. A file that is not
//  here has nothing to wait for: photo pixels stay on the device the photo was
//  added on — see *Settled decisions* in the repository instructions — so that
//  page explains itself and offers nothing, because both of the other page's
//  buttons would be lies about what pressing them does.
//
//  The toolbar is held to that same rule, which it is easy not to be: it is
//  drawn once for the screen rather than per page, so a button that suits the
//  picture in front of the hiker is not thereby a button that suits the next
//  one. *Share* is the one this bites — a page with no file behind it would
//  otherwise raise the share sheet and then fail inside it, which is the
//  failure arriving after the gesture rather than in place of it. Which pages
//  have a file is ``HikePhotoViewer/shareablePhotos``.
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
    /// The sheet under the gallery, lowered by *Show on map* to bring the map
    /// into view. `nil` in a preview or a test that has no sheet under it.
    var presentation: SheetPresentation?
    /// The pins on the map, the photograph's own opened by *Show on map*.
    /// `nil` in a preview or a test that has no map behind it.
    var photoPins: PhotoMapPinController?
    var store: HikePhotoStore = .shared

    @Environment(\.photoGallery) private var gallery

    /// The page the scroll view is resting on, as it reports it.
    @State private var currentID: UUID?
    /// The last page it named. The scroll view reports `nil` for a moment
    /// after the gallery opens, which a first swipe can land in, and the
    /// bars go on describing the photograph on screen through it rather
    /// than calling it *Photo*.
    @State private var lastPageID: UUID?
    @State private var didRestoreStart = false
    /// Up while the trash button is waiting for an answer. The gallery entry
    /// belongs to the synced hike, so deleting it affects every synced device
    /// even when this one has no file. Any local OpenHikes copy goes with it.
    @State private var showDeleteConfirmation = false
    /// Up when the store refused that Delete. The photograph is back on
    /// screen under it, so deleting again is the retry.
    @State private var isShowingDeletionRefusal = false

    /// The photographs whose files are on this device, as the pages that drew
    /// them found out.
    ///
    /// What *Share* is offered on. `ShareLink` builds its item up front and
    /// only reaches the file when the system asks the exporter for it — by
    /// which time the sheet is up and the only thing left to do is throw
    /// ``HikePhotoFile/NotOnThisDevice``, in front of a hiker who has already
    /// chosen who they were sending it to. So the question is asked before the
    /// button is offered rather than after it is pressed.
    ///
    /// Filled from the pages' own loads rather than by a check of its own, for
    /// two reasons that agree: every page already learns this on the way to
    /// drawing itself — a decode that returned a picture is a file that is
    /// there — and ``HikePhotoStore/hasImage(for:)`` asserts it is off the
    /// main thread, which is exactly where a toolbar's condition is evaluated.
    @State private var shareablePhotos: Set<UUID> = []

    /// The sorted gallery, read once per body pass and handed down, and
    /// sorted only when the hike's photographs or their times have changed.
    ///
    /// It used to be a computed property, which made every use of it look free
    /// — and there were six, so a swipe cost six full sorts of the hike's
    /// photos, each one allocating a `uuidString` per comparison. Read once
    /// per pass, it was still a sort per pass, and a page turned, a tap on
    /// Delete that only asks, and a page finding its file are each a pass
    /// that moves no photograph. See ``OrderedHikePhotos``.
    @State private var ordering = OrderedHikePhotos()

    var body: some View {
        let photos = ordering.photos(of: hike)
        let currentIndex = ordering.index(of: pageID)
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
            // Assigning the scroll position before the scroll view exists is
            // ignored, so the opening photo is set on the first appearance and
            // never again: a re-entry after a delete keeps whatever the hiker
            // was last looking at.
            guard !didRestoreStart else { return }
            didRestoreStart = true
            currentID = ordering.index(of: startID) == nil ? photos.first?.id : startID
        }
        .onChange(of: currentID) { _, id in
            // A scroll view may report nil while its host is being removed.
            guard let id else { return }
            lastPageID = id
            gallery?.turn(to: .hike(id))
        }
        .onChange(of: gallery?.step) { _, request in
            guard let request else { return }
            step(by: request.offset)
        }
        // A viewer with nothing left to view is a dead end; deleting the last
        // photo returns to the hike.
        .onChange(of: photos.isEmpty) { _, isEmpty in
            if isEmpty { gallery?.close(.withItsPhotograph) }
        }
        .confirmationDialog(
            "Delete this photograph?",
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
            currentID: $currentID,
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
        // Beside *show me where this was* rather than beyond the spacer below,
        // because the two belong together: both take the photograph somewhere
        // and neither destroys it. The capsule around the pair is what says so.
        // Absent rather than disabled on a page with no file behind it. A
        // disabled button is still an offer — it says *not now* about
        // something that is never going to be available here — and the page
        // underneath is already saying the whole of it. See
        // ``shareablePhotos``, and note that it arrives with the picture: the
        // button is not there for the moment a page is still loading, which is
        // the same moment there is nothing on screen to share.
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
        // Two items, split rather than one group: *show me where this was* and
        // *delete this* share a placement and nothing else, and a single glass
        // capsule around both puts the destructive one a fingertip from the
        // harmless one with no edge between them. See ``GlassToolbarSpacer``.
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

    /// The page the bars and the step buttons are about: the one the scroll
    /// view last named, through the moments it names none, and before it has
    /// named any the photograph the gallery was opened on.
    private var pageID: UUID? { currentID ?? lastPageID ?? startID }

    /// The index `offset` steps away, or `nil` at either end.
    private func destination(from index: Int?, by offset: Int, in photos: [HikePhoto]) -> Int? {
        guard let index else { return nil }
        let target = index + offset
        return photos.indices.contains(target) ? target : nil
    }

    private func step(by offset: Int) {
        let photos = ordering.photos(of: hike)
        guard let target = destination(
            from: ordering.index(of: pageID),
            by: offset,
            in: photos
        ) else { return }
        withAnimation { currentID = photos[target].id }
    }

    /// Remembers what a page's load found out about its file.
    ///
    /// By identifier rather than by index, because pages are recycled and the
    /// answer belongs to the photograph rather than to the position it was
    /// read at.
    private func noteFile(for id: UUID, found: Bool) {
        if found {
            shareablePhotos.insert(id)
        } else {
            shareablePhotos.remove(id)
        }
    }

    /// Takes the photograph out of the hike, and moves the gallery to where
    /// the answer leaves it: beside it once it has gone, and on it still when
    /// the store refused — see ``PhotoViewerDeletion``.
    private func delete(_ photo: HikePhoto) {
        let deletion = PhotoViewerDeletion.delete(
            photo,
            from: hike,
            among: ordering.photos(of: hike),
            store: store,
            save: PhotoViewerDeletion.save
        )
        currentID = deletion.page
        if deletion.isRefused { isShowingDeletionRefusal = true }
    }
}

/// Hands the photograph itself to the share sheet.
///
/// The stored file rather than a re-encode, and named after the hike and the
/// page rather than after the store's own file — see ``HikePhotoFile``, which
/// argues both.
///
/// Built here rather than inside ``HikePhotoFile`` because the two facts it
/// needs are on this side of the main actor: the photograph is a `@Model` and
/// the position is the viewer's own, and what crosses into the exporter is a
/// path and a string.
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
                // What the viewer's own title says, so the sheet's header and
                // the screen behind it agree about which picture is going.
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
    /// `nil` for every other photograph.
    ///
    /// The licence it came under asks for the author, the licence and a link
    /// to the source wherever the picture is passed on. The file carries them
    /// in its own metadata — see ``HikePhotoFile`` — and they go as the
    /// message beside it too, where a receiver shows a message: the same line
    /// the viewer draws over it, and the links.
    private var attribution: Text? {
        CommonsPhotoCredit(photo).map { Text(verbatim: $0.notice) }
    }
}
