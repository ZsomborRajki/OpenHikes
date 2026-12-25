//
//  MapSheetCovers.swift
//  OpenHikes
//
//  What is presented over the map sheet's contents, where a push lands behind
//  it: a finished walk's summary stays away, and the Home Screen's quick
//  action closes it.
//
//  Through UIKit, whose one dismissal from the contents takes everything over
//  them: a screen's own sheet, a place card with *Map Modes* on it, the
//  camera, a system picker, a share sheet SwiftUI never presented. SwiftUI
//  lowers the flag of each one of its own that goes this way, the file
//  importer's aside.
//

import SwiftUI
import UIKit

@MainActor
final class MapSheetCovers {
    /// A controller inside the map sheet's contents, in the sheet or in the
    /// side panel, whichever holds them.
    weak var anchor: UIViewController?

    /// Whether anything is presented over the contents. A photograph is not:
    /// ``PhotoGallery`` has a window of its own.
    var isUp: Bool { contents?.presentedViewController != nil }

    /// Whether the last thing presented is an alert, over the contents or over
    /// a cover that would take it down.
    var isAlertInFront: Bool {
        var front = contents?.presentedViewController
        while let next = front?.presentedViewController { front = next }
        return Self.isAlert(front)
    }

    /// Closes them, and returns once they have gone. An alert that is alone
    /// over the contents is left, because it waits for an answer, and the
    /// answer to this is whether there is one.
    func close() async -> Bool {
        guard let contents else { return false }
        // A presentation still on its way refuses a dismissal.
        if let transition = contents.presentedViewController?.transitionCoordinator {
            await finished(transition)
        }
        guard let cover = contents.presentedViewController else { return false }
        if Self.isAlert(cover) { return true }
        await withCheckedContinuation { gone in
            contents.dismiss(animated: true) { gone.resume() }
        }
        // The one cover nobody hears about: left alone, the file importer's
        // flag stays up, and *Import GPX* opens nothing until the next launch.
        if let picker = cover as? UIDocumentPickerViewController {
            picker.delegate?.documentPickerWasCancelled?(picker)
        }
        return false
    }

    private static func isAlert(_ controller: UIViewController?) -> Bool {
        (controller as? UIAlertController)?.preferredStyle == .alert
    }

    /// The controller the contents present from.
    private var contents: UIViewController? {
        var controller = anchor
        while let parent = controller?.parent { controller = parent }
        return controller
    }

    /// UIKit may run the completion even where it answers that nothing was
    /// queued, so whichever comes first resumes, and only that one.
    private func finished(_ transition: any UIViewControllerTransitionCoordinator) async {
        await withCheckedContinuation { continuation in
            var waiting: CheckedContinuation<Void, Never>? = continuation
            let finish = {
                waiting?.resume()
                waiting = nil
            }
            if !transition.animate(alongsideTransition: nil, completion: { _ in finish() }) { finish() }
        }
    }
}

extension View {
    /// Marks the map sheet's contents as what `covers` closes everything over.
    func mapSheetCovers(_ covers: MapSheetCovers) -> some View {
        background {
            MapSheetCoversAnchor(covers: covers)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct MapSheetCoversAnchor: UIViewControllerRepresentable {
    let covers: MapSheetCovers

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        covers.anchor = controller
    }
}
