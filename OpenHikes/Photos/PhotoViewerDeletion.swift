//
//  PhotoViewerDeletion.swift
//  OpenHikes
//
//  Where the hike's gallery goes when its Delete is answered.
//
//  A removal moves the gallery in the same pass, because `scrollPosition` left
//  on an id that is gone stays blank: to the next photograph, or the one before
//  it at the end, or to none, which closes the gallery. A removal the store
//  refuses keeps the page, and the gallery says why.
//

import Foundation
import OpenHikesData
import SwiftData
import SwiftUI

struct PhotoViewerDeletion {
    /// The photograph to show, or `nil` once the last has gone.
    let page: UUID?
    let isRefused: Bool

    /// - Parameter photos: The gallery as it is drawn, `photo` still in it.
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

    /// The save the gallery's Delete commits through, which
    /// `--ui-test-refuse-photo-deletion` makes fail.
    static var save: (ModelContext) throws -> Void {
        #if DEBUG
        if AppLaunchEnvironment.launch.refusesPhotoDeletion {
            return { _ in throw CocoaError(.fileWriteUnknown) }
        }
        #endif
        return { try $0.save() }
    }
}

extension View {
    /// Only what to do: the photograph is back on screen under this, so the
    /// gallery's own Delete is the retry.
    func photoDeletionRefusalAlert(isPresented: Binding<Bool>) -> some View {
        alert("Couldn’t Delete Photo", isPresented: isPresented) {
            Button("OK", role: .cancel) { /* dismisses */ }
        } message: {
            Text("Check that the device has storage available, then try again.")
        }
    }
}
