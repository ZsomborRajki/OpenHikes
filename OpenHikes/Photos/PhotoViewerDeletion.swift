//
//  PhotoViewerDeletion.swift
//  OpenHikes
//
//  Where the hike's gallery goes when its Delete is answered.
//
//  The gallery moves off a photograph in the same pass that takes it out of
//  the hike: removing the page the scroll view rests on leaves
//  `scrollPosition` pointing at an id that no longer exists, and the view
//  stays blank until something else moves it. So a removal that lands moves
//  the gallery to the photograph after it, or the one before it at the end,
//  or to no page once the last has gone, which closes the gallery.
//
//  A removal the store refuses puts the photograph back — see
//  ``HikePhotoImport/remove(_:from:store:save:)`` — and the gallery used to
//  have moved on before it knew (#1719): to the photograph beside it with
//  nothing said, or, in a gallery of one, to no page at all over a photograph
//  still in the hike. So the page is decided by the answer. A refusal keeps
//  the gallery on the photograph it was asked to delete, with its Delete
//  still there to try again, and the gallery says why nothing changed.
//

import Foundation
import OpenHikesData
import SwiftData
import SwiftUI

/// The page a hike's gallery rests on after its Delete, and whether the store
/// refused it.
struct PhotoViewerDeletion {
    /// The photograph to show: the one beside the photograph deleted, `nil`
    /// once the last has gone, or the photograph itself when the store
    /// refused to let it go.
    let page: UUID?
    /// Whether the store refused the removal, which the gallery says.
    let isRefused: Bool

    /// Takes `photo` out of `hike`, and answers where the gallery goes.
    ///
    /// - Parameter photos: The gallery as it is drawn, in order, with `photo`
    ///   still in it, which is where its neighbors are read from.
    /// - Parameter save: The commit the removal goes through — see
    ///   ``HikePhotoImport/remove(_:from:store:save:)``, and ``save`` for the
    ///   one the gallery hands it.
    static func delete(
        _ photo: HikePhoto,
        from hike: Hike,
        among photos: [HikePhoto],
        store: HikePhotoStore,
        save: (ModelContext) throws -> Void
    ) -> Self {
        guard HikePhotoImport.remove(photo, from: hike, store: store, save: save) else {
            return Self(page: photo.id, isRefused: true)
        }
        let index = photos.firstIndex { $0.id == photo.id }
        let neighbor = index.flatMap { index in
            [index + 1, index - 1].first { photos.indices.contains($0) }
        }
        return Self(page: neighbor.map { photos[$0].id }, isRefused: false)
    }

    /// The save the gallery's Delete commits through. A refused write is not
    /// something automation can ask a disk for, so
    /// `--ui-test-refuse-photo-deletion` supplies one, as
    /// `--ui-test-refuse-hike-deletion` does for the hikes list.
    static var save: (ModelContext) throws -> Void {
        #if DEBUG
        if AppLaunchEnvironment.refusesPhotoDeletion {
            return { _ in throw CocoaError(.fileWriteUnknown) }
        }
        #endif
        return { try $0.save() }
    }
}

extension View {
    /// Says that a photograph the hiker deleted is still in the hike.
    ///
    /// Only what to do, in the words a refused hike or place removal uses:
    /// the photograph is back on screen under it, so the gallery's own Delete
    /// is the retry.
    func photoDeletionRefusalAlert(isPresented: Binding<Bool>) -> some View {
        alert("Couldn’t Delete Photo", isPresented: isPresented) {
            Button("OK", role: .cancel) { /* dismisses */ }
        } message: {
            Text("Check that the device has storage available, then try again.")
        }
    }
}
