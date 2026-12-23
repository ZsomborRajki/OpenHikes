//
//  HostedWindow.swift
//  OpenHikesTests
//
//  What a suite needs to have SwiftUI run a view for it: a window of the
//  host app's scene, and a count of the passes a body was charged for.
//

import SwiftUI
import Testing
import UIKit

/// A view in a window of the host app's scene. A window with no scene never
/// lays out.
struct HostedWindow {
    private static let phoneWidth: CGFloat = 390
    private static let phoneHeight: CGFloat = 844
    static let phone = CGSize(width: phoneWidth, height: phoneHeight)

    let window: UIWindow

    /// Read off the window and never kept beside it: a controller this held
    /// on to would keep its views and what they observe alive past
    /// ``dismiss()``.
    var root: UIViewController? { window.rootViewController }

    init(_ view: some View, size: CGSize = phone) throws {
        try self.init(controller: UIHostingController(rootView: view), size: size)
    }

    init(controller: UIViewController, size: CGSize = phone) throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first,
            "app-hosted tests run inside the app, which has a scene"
        )
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
    }

    /// Applies what the last change invalidated, now.
    func render() {
        root?.view.setNeedsLayout()
        window.layoutIfNeeded()
    }

    /// Waits for `condition`, laying the window out at every check, and
    /// records an issue if it never holds. Left to UIKit's own passes, a
    /// window hosted beside the app's runs each body but skips some
    /// `onChange` actions.
    func settle(
        until description: Comment,
        sourceLocation: SourceLocation = #_sourceLocation,
        condition: @escaping @MainActor () -> Bool
    ) async {
        await settleDelegateHop(until: description, sourceLocation: sourceLocation) {
            render()
            return condition()
        }
    }

    /// Takes the window down with whatever it presents. Call it from a
    /// `defer`: a window left up keeps its views and their observations alive
    /// for the rest of the run.
    func dismiss() {
        root?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }
}

/// Counts `body` evaluations. A class so the count survives the value-type
/// copies SwiftUI makes of the view itself.
@MainActor
final class BodyCounter {
    private(set) var count = 0

    func record() { count += 1 }
}
