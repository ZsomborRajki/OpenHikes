//
//  HikePlaceAdderSession.swift
//  OpenHikes
//
//  What *Add Place*'s form has been told and handed. ``SheetPresentation``
//  keeps it while the form is on the stack, because a rotation moves the form
//  between the sheet and the side panel, which replaces the view with all of
//  its `@State`. Held there, a turn would lose the name and the photographs,
//  and take down an open camera.
//
//  Released with its route (``SheetRetained``), because the photographs held
//  here are whole camera frames.
//

import Foundation
import Observation
import PhotosUI
import SwiftUI

@Observable
final class HikePlaceAdderSession: SheetSession {
    /// See ``LocationManager``'s deinit.
    nonisolated deinit { /* intentionally empty */ }

    /// A reference of its own, so a keystroke changes the name and not the
    /// session: see ``HikePlaceDraft``.
    let draft = HikePlaceDraft()
    /// What was taken or picked and is waiting for *Add*, in that order.
    private(set) var photos: [HikePlaceStagedPhoto] = []
    /// The form's own camera and picker. Here, so that a camera a turn took
    /// down is presented again by the form in the new host.
    var capture = PhotoCaptureState()
    /// Photographs still being read into the strip. *Add* waits for them: it
    /// files what the strip holds, and one that arrived a moment later would be
    /// lost.
    private(set) var stagingCount = 0
    var isAdding = false
    /// The place, once it is on the hike, while an alert about a photograph
    /// that did not make it is still up. The place's screen opens when the
    /// alert goes.
    var addedID: UUID?
    /// Set when *Add*'s save was refused. The form stays up as it was, so *Add*
    /// again is the retry.
    var refusal: HikePlaceRefusal?

    /// Holds a frame straight off the camera, once the strip has a thumbnail of
    /// it.
    @discardableResult func stage(_ frame: CapturedFrame) -> Task<Void, Never> {
        stagingCount += 1
        return Task {
            defer { stagingCount -= 1 }
            let thumbnail = await HikePlaceStagedPhoto.thumbnail(of: frame.image)
            photos.append(HikePlaceStagedPhoto(source: .captured(frame), thumbnail: thumbnail))
        }
    }

    /// Loads what was picked now and not at *Add*, so a picture that cannot be
    /// read is reported while the hiker is still choosing.
    @discardableResult func stage(_ items: [PhotosPickerItem]) -> Task<Void, Never> {
        stage(picks: items.map { item in
            Pick(assetLocalIdentifier: item.itemIdentifier) {
                try? await item.loadTransferable(type: Data.self)
            }
        })
    }

    /// One picked picture and how its bytes are read. The suites hand them
    /// over, because they have no picker.
    struct Pick {
        let assetLocalIdentifier: String?
        let load: () async -> Data?
    }

    @discardableResult func stage(picks: [Pick]) -> Task<Void, Never> {
        stagingCount += 1
        return Task {
            defer { stagingCount -= 1 }
            for pick in picks {
                guard let data = await pick.load() else {
                    capture.failure = .importFailed
                    continue
                }
                let thumbnail = await HikePlaceStagedPhoto.thumbnail(of: data)
                photos.append(HikePlaceStagedPhoto(
                    source: .picked(data, assetLocalIdentifier: pick.assetLocalIdentifier),
                    thumbnail: thumbnail
                ))
            }
        }
    }

    func remove(_ id: UUID) {
        photos.removeAll { $0.id == id }
    }

    /// Nothing: a picture still being read in lands here, and goes with this.
    func end() { /* intentionally empty */ }
}
