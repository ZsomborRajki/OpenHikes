//
//  LimitedLibraryPresenter.swift
//  OpenHikes
//
//  The view controller PhotoKit's limited-library picker is presented from.
//
//  Not the window's `rootViewController`, which is always presenting the app's
//  sheet. A controller that is already presenting refuses with a line in the
//  console: PhotoKit's completion handler is never called, and the `await` on
//  it never returns. So an invisible controller stands in the screen that asks
//  (``SwiftUICore/View/limitedLibraryAnchor(_:)``).
//

import SwiftUI

#if os(iOS)
import UIKit
#endif

/// With no anchor it presents nothing, so a suite can drive the flow with no
/// screen.
@MainActor
final class LimitedLibraryPresenter {
    #if os(iOS)
    /// Set by the anchor while it is on screen. Weak, or a dismissed screen's
    /// controller would live for as long as this does.
    weak var anchor: UIViewController?

    /// The topmost controller over the anchor, or `nil` when it is not on
    /// screen.
    ///
    /// The walk up comes before the window check: a `.fullScreen` presentation
    /// takes the presenting controller's view out of the window, so an anchor
    /// under one has no window and is still presentable one step up.
    var presentingViewController: UIViewController? {
        guard var controller = anchor else { return nil }
        while let presented = controller.presentedViewController {
            controller = presented
        }
        guard controller.view.window != nil else { return nil }
        return controller
    }
    #endif
}

#if os(iOS)
private struct LimitedLibraryAnchor: UIViewControllerRepresentable {
    let presenter: LimitedLibraryPresenter

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(
        _ controller: UIViewController,
        context: Context
    ) {
        // On every update: SwiftUI may make a new controller for the same
        // representable, and the old one's view is in no window.
        presenter.anchor = controller
    }
}
#endif

extension View {
    /// Gives `presenter` a controller inside this screen to present from. In a
    /// `.background`, which keeps the controller's view in the window: a
    /// detached controller cannot present.
    func limitedLibraryAnchor(
        _ presenter: LimitedLibraryPresenter
    ) -> some View {
        #if os(iOS)
        background {
            LimitedLibraryAnchor(presenter: presenter)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        #else
        self
        #endif
    }
}
