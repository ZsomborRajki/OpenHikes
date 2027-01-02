//
//  CameraPicker.swift
//  OpenHikes
//
//  The camera itself, and the permission it needs, asked for only when the
//  hiker opens the camera.
//
//  `UIImagePickerController` and not an `AVCapturePhotoOutput` session: it is
//  the system's own camera, flash, focus and retake included, and its camera
//  source is not deprecated.
//

import AVFoundation
import SwiftUI
import UIKit

/// Whether the app may use the camera, asked for on demand.
nonisolated enum CameraAccess {
    enum Outcome: Equatable {
        /// Refused, or restricted by a policy the user can't change here.
        /// Either way the only thing left to offer is Settings.
        case denied
        case granted
        /// No camera on this device — a simulator, chiefly, which is also
        /// where the UI tests run.
        case unavailable
    }

    @MainActor
    static func request() async -> Outcome {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            return .unavailable
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
                ? .granted
                : .denied
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }
}

/// The system camera, presented full screen.
///
/// Hands back the captured frame in a box rather than a `UIImage`: the
/// encoding that follows runs off the main thread, and this is where the image
/// crosses that boundary — see ``CapturedFrame``.
struct CameraPicker: UIViewControllerRepresentable {
    var onCapture: (CapturedFrame) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(
        _ controller: UIImagePickerController,
        context: Context
    ) {
        // Nothing to push at it: the picker is configured once and then owns
        // its own state until it reports a result.
    }

    final class Coordinator: NSObject,
        UIImagePickerControllerDelegate,
        UINavigationControllerDelegate {
        private let onCapture: (CapturedFrame) -> Void
        private let onCancel: () -> Void

        init(
            onCapture: @escaping (CapturedFrame) -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            // `.originalImage`, never `.editedImage`: no editing is offered, so
            // the edited key is absent, and falling back to it would be a
            // silent way to store a crop nobody asked for.
            guard let image = info[.originalImage] as? UIImage else {
                onCancel()
                return
            }
            // The shutter time is only here: the `UIImage` has no metadata. See
            // ``CameraCaptureMetadata``.
            let metadata = info[.mediaMetadata] as? [String: Any]
            onCapture(
                CapturedFrame(
                    image: image,
                    capturedAt: metadata.flatMap { properties in
                        CameraCaptureMetadata.capturedAt(in: properties)
                    }
                )
            )
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
