//
//  PhotoCapturePresentation.swift
//  OpenHikes
//
//  Where the camera and the photo picker are put on screen, and the alerts that
//  say what they could not do.
//
//  All of it goes on the sheet's *contents*: a picker, a cover or an alert
//  attached to the view that presents the permanent sheet is never presented,
//  and an alert can take the sheet down. See ``MapScreenAlerts``.
//

import OpenHikesShared
import PhotosUI
import SwiftUI

struct PhotoCaptureState {
    var showCamera = false
    var showLibraryPicker = false
    var pickedPhotos: [PhotosPickerItem] = []
    /// Drives the alert that offers Settings.
    var cameraAccessDenied = false
    var failure: Failure?

    /// What the hiker has lost differs: a capture that could not be kept is
    /// gone, and a failed import is still in the library.
    enum Failure: Equatable {
        /// The hike it was taken for was deleted, or the recording ended with
        /// nothing to keep.
        case captureHikeGone
        case captureNotStored
        case importFailed
    }

    mutating func openLibrary() {
        pickedPhotos = []
        showLibraryPicker = true
    }
}

extension Binding<PhotoCaptureState> {
    /// Presents the camera, or the alert that offers Settings. A device with no
    /// camera is told nothing, because Settings could change nothing.
    ///
    /// On the binding, because a `mutating` method is a write whichever case it
    /// meets, and redraws the screen that holds the state.
    func openCamera(_ answer: CameraAccess.Outcome) {
        switch answer {
        case .granted: wrappedValue.showCamera = true
        case .denied: wrappedValue.cameraAccessDenied = true
        case .unavailable: break
        }
    }
}

extension View {
    /// - Parameters:
    ///   - state: Held by whatever presents them: the root view, *Add Place*'s
    ///     form or a place's card.
    ///   - onPicked: Items that still have to be loaded, which is I/O and
    ///     belongs in the caller's task.
    ///   - onClosed: The camera or the picker has gone, after what it handed
    ///     over, if anything.
    func photoCapturePickers(
        _ state: Binding<PhotoCaptureState>,
        onCaptured: @escaping (CapturedFrame) -> Void,
        onPicked: @escaping ([PhotosPickerItem]) -> Void,
        onClosed: @escaping () -> Void = { /* nothing to let go of */ }
    ) -> some View {
        modifier(
            PhotoCapturePickers(
                state: state,
                onCaptured: onCaptured,
                onPicked: onPicked,
                onClosed: onClosed
            )
        )
    }

    func photoCaptureAlerts(_ state: Binding<PhotoCaptureState>) -> some View {
        modifier(PhotoCaptureAlerts(state: state))
    }
}

private struct PhotoCapturePickers: ViewModifier {
    @Binding var state: PhotoCaptureState
    let onCaptured: (CapturedFrame) -> Void
    let onPicked: ([PhotosPickerItem]) -> Void
    let onClosed: () -> Void

    /// Each one picked is loaded, placed and written in turn, with no progress
    /// to show for it.
    private static let selectionLimit = 10

    func body(content: Content) -> some View {
        content
            // Full screen, because a sheet would cut into the viewfinder.
            .fullScreenCover(isPresented: $state.showCamera) {
                CameraPicker(
                    onCapture: { frame in
                        state.showCamera = false
                        onCaptured(frame)
                    },
                    onCancel: { state.showCamera = false }
                )
                .ignoresSafeArea()
            }
            // `PhotosPicker` runs out of process, so importing needs no
            // photo-library permission and raises no prompt.
            .photosPicker(
                isPresented: $state.showLibraryPicker,
                selection: $state.pickedPhotos,
                maxSelectionCount: Self.selectionLimit,
                matching: .images,
                photoLibrary: .shared()
            )
            .onChange(of: state.pickedPhotos) { _, items in
                guard !items.isEmpty else { return }
                onPicked(items)
                state.pickedPhotos = []
            }
            // Below the one above, because the picker hands over its selection
            // and closes in one update, and the two run in this order.
            .onChange(of: state.showCamera || state.showLibraryPicker) { _, isShown in
                if !isShown { onClosed() }
            }
    }
}

private struct PhotoCaptureAlerts: ViewModifier {
    @Binding var state: PhotoCaptureState

    func body(content: Content) -> some View {
        content
            .alert("Camera Access Off", isPresented: $state.cameraAccessDenied) {
                OpenSettingsLink.link
                Button("Not Now", role: .cancel) { /* dismiss */ }
            } message: {
                Text("OpenHikes needs the camera to take photos. You can still add photos from your library.")
            }
            // This alert is the only trace of a lost capture, so it is felt as
            // well as read: the frame is not retained, and the library has a
            // copy only if the hiker asked for one.
            .alert(
                failureTitle,
                isPresented: $state.failure.isPresent()
            ) {
                Button("OK", role: .cancel) { /* dismiss */ }
            } message: {
                Text(failureMessage)
            }
            .sensoryFeedback(trigger: state.failure) { _, failure in
                failure == nil ? nil : HapticMoment.outcomeFailed.feedback
            }
    }

    private var failureTitle: LocalizedStringKey {
        switch state.failure {
        case .captureHikeGone, .captureNotStored: "Couldn\u{2019}t Save Photo"
        case .importFailed, nil: "Couldn\u{2019}t Add Photo"
        }
    }

    private var failureMessage: LocalizedStringKey {
        switch state.failure {
        case .captureHikeGone:
            """
            The hike you took this photo for is no longer in OpenHikes, so the \
            photo couldn\u{2019}t be added to it.
            """
        case .captureNotStored:
            """
            OpenHikes couldn\u{2019}t store the photo you just took, so it \
            hasn\u{2019}t been added to this hike. Check that your device has \
            free space and try again.
            """
        case .importFailed, nil:
            """
            At least one photo couldn\u{2019}t be added to this hike. \
            It\u{2019}s still in your photo library.
            """
        }
    }
}
