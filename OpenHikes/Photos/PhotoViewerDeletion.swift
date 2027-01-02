//
//  PhotoViewerDeletion.swift
//  OpenHikes
//
//  Where the hike's gallery goes when a photograph leaves it, by its own Delete
//  or by one on another device: to the next photograph, or the one before it at
//  the end, or to none, which closes the gallery.
//
//  The gallery has to be moved, because a `scrollPosition` left on an id that
//  is gone shows a neighbor and goes on naming the photograph that went, and
//  the bars find nothing to describe. A removal the store refuses keeps the
//  page, and the gallery says why.
//

import Foundation
import OpenHikesData
import SwiftData
import SwiftUI

struct PhotoViewerDeletion {
    /// The photograph to show, or `nil` once the last has gone.
    let page: UUID?
    let isRefused: Bool

    /// `nil` for a photograph that is not among `photos`, because another
    /// device deleted it while the question was up: the gallery has moved.
    static func delete(
        _ photo: HikePhoto,
        from hike: Hike,
        among photos: [HikePhoto],
        store: HikePhotoStore,
        save: (ModelContext) throws -> Void
    ) -> Self? {
        guard photos.contains(where: { $0.id == photo.id }) else { return nil }
        guard HikePhotoImport.remove(photo, from: hike, store: store, save: save) else {
            return Self(page: photo.id, isRefused: true)
        }
        let left = photos.map(\.id).filter { $0 != photo.id }
        return Self(page: page(leaving: photo.id, of: photos.map(\.id), for: left), isRefused: false)
    }

    /// The page to rest on when the gallery's photographs go from `before` to
    /// `now`: `current` while it is still there, and otherwise the nearest after
    /// it that is left, or before it.
    static func page(leaving current: UUID, of before: [UUID], for now: [UUID]) -> UUID? {
        let left = Set(now)
        if left.contains(current) { return current }
        guard let index = before.firstIndex(of: current) else { return now.first }
        return before[index...].first(where: left.contains) ?? before[..<index].last(where: left.contains)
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
