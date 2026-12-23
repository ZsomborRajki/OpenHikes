//
//  PhotoDiscoverySession.swift
//  OpenHikes
//
//  *Find Photos of This Hike*, held where a rotation cannot reach it.
//
//  A rotation moves the hike's screen between the sheet and the side panel and
//  replaces the photo section, with every `@State` it had. So the hike's
//  ``HikeDetailInteraction`` keeps this until the hike's last screen leaves the
//  stack, and the section in the new host presents the same sheet again, on the
//  same search and the same choice.
//
//  ``isPresented`` tells a rotation from a close: a sheet the hiker closed has
//  written it back, and one a rotation took away has not. It is also how the
//  Add button closes the sheet. An import goes on through a rotation, and the
//  dismiss action of the sheet its button was drawn in would close nothing.
//

import Observation
import OpenHikesData

@Observable
final class PhotoDiscoverySession: SheetSession {
    /// Nonisolated, because a release off the main actor would trap — see
    /// ``LocationManager``'s deinit.
    nonisolated deinit { /* intentionally empty */ }

    /// Whether the sheet is up over the hike's screen.
    var isPresented = false
    /// The search, what it found and what the hiker chose, reset by ``start()``
    /// for each presentation.
    let controller: PhotoDiscoveryController

    /// - Parameter controller: Handed in only by a suite.
    ///   ``PhotoLibrarySource`` is what lets UI automation drive this without a
    ///   photo library.
    init(controller: PhotoDiscoveryController = PhotoDiscoveryController(reader: PhotoLibrarySource.reader())) {
        self.controller = controller
    }

    /// *Find Photos of This Hike*: a new question every time, put to a
    /// controller reset in the tap, before the sheet's first pass reads it.
    func start() {
        controller.reset()
        isPresented = true
    }

    /// The Add button: imports what the hiker chose, and closes the sheet once
    /// something has landed and nothing is left to review.
    ///
    /// It is the phase that says nothing is left, not an empty list: a line
    /// that moved during the import has a search under way for the rest. A
    /// stopped import hands back no count, so a sheet opened again since stays
    /// open.
    func importChosen(into hike: Hike, store: HikePhotoStore = .shared) async {
        let added = await controller.runImport(into: hike, store: store)
        if let added, added > 0, controller.phase == .empty { isPresented = false }
    }

    /// The sheet has gone. Closed, it takes its import with it. Taken away by a
    /// rotation, it leaves the import to land in the sheet the other host
    /// presents.
    func closed() {
        guard !isPresented else { return }
        controller.cancelImport()
    }

    /// The hike's screens have left the stack, sheet and all: the one close
    /// ``isPresented`` is not written back for.
    func end() {
        isPresented = false
        controller.cancelImport()
    }
}
