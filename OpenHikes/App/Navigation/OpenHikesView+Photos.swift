//
//  OpenHikesView+Photos.swift
//  OpenHikes
//
//  What happens between the camera pill and a photo on a hike: permission only
//  where it is needed, what the photo is of at the moment it is taken, and the
//  app's own copy before anything optional. A refused photo-library save, or a
//  route with nothing to pin to, must never lose the picture.
//

import OpenHikesData
import PhotosUI
import SwiftData
import SwiftUI

extension OpenHikesView {
    /// Opens the camera, asking for access first if this is the first time.
    func presentCamera() async {
        let answer = await CameraAccess.request()
        $photoPresentation.openCamera(answer)
        if answer != .granted { photoCapture.requestEnded() }
    }

    /// Files a frame from the camera under the hike the camera was opened for.
    ///
    /// Asked now rather than when the camera opened, and with the frame's
    /// shutter time, because the walk goes on, and can be stopped from
    /// elsewhere, while the viewfinder and its review screen are up.
    func attachCapturedPhoto(_ frame: CapturedFrame) {
        guard let subject = photoCapture.currentSubject(shutter: frame.capturedAt) else {
            photoPresentation.failure = .captureHikeGone
            return
        }
        Task {
            let stored = await HikePhotoImport.add(
                captured: frame,
                to: subject.hike,
                coordinate: await subject.pin(atShutter: frame.capturedAt),
                mirroredBy: savePhotosToLibrary ? PhotoLibraryWriter() : nil,
                placeID: subject.placeID
            )
            // There is no other copy of the frame, so a photo that could not
            // be stored has to be reported.
            if stored == nil {
                photoPresentation.failure = subject.hike.isAttached ? .captureNotStored : .captureHikeGone
            }
        }
    }

    /// Files assets picked from the library.
    ///
    /// Each is placed by when it was taken against the walk's clock, and by
    /// the position the camera recorded: see ``PickedPhotoPlacement``. Only a
    /// photo with no usable position falls back to the anchor in force when
    /// the picker closed. A pick filed under a place is pinned to the place
    /// and nowhere else.
    ///
    /// Nothing is mirrored to the photo library, where it already is. Each
    /// asset's identity travels with its bytes, which stops the same
    /// photograph being attached twice, or offered again by a later scan of
    /// the library.
    func attachPickedPhotos(_ items: [PhotosPickerItem]) {
        guard let subject = photoCapture.currentSubject() else {
            photoPresentation.failure = .importFailed
            return
        }
        // Named here, on the hike's actor, and read and indexed off it, once
        // for the selection and again only if its line moves meanwhile: see
        // ``PickedPhotoWork``. A hike holding unsaved edits is read here
        // instead, and a selection filed under a place reads nothing.
        let source = subject.pickerSearchSource
        photoCapture.runLibraryImport {
            var plan = await PickedPhotoWork.standard.plan(from: source)
            let fallback = await subject.pin(atShutter: nil)
            for item in items {
                guard !Task.isCancelled else { return }
                // The hiker can pop back and delete the hike while the
                // selection is still loading.
                guard subject.hike.isAttached else { return }
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    photoPresentation.failure = .importFailed
                    continue
                }
                let stored = await HikePhotoImport.addPicked(
                    data,
                    to: subject.hike,
                    plan: &plan,
                    fallback: fallback,
                    assetLocalIdentifier: item.itemIdentifier,
                    placeID: subject.placeID
                )
                if stored == nil, subject.hike.isAttached {
                    photoPresentation.failure = .importFailed
                }
            }
        }
    }
}
