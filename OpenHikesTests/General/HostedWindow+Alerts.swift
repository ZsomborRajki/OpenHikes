//
//  HostedWindow+Alerts.swift
//  OpenHikesTests
//

import Foundation
import Testing
import UIKit

extension HostedWindow {
    /// The alert in front of everything else, on its way up or down included.
    var frontAlert: UIAlertController? {
        var top = root
        while let presented = top?.presentedViewController { top = presented }
        return top as? UIAlertController
    }

    /// The alert, once it has come up.
    var shownAlert: UIAlertController? {
        guard let alert = frontAlert, alert.viewIfLoaded?.window != nil, !alert.isBeingPresented,
              !alert.isBeingDismissed else { return nil }
        return alert
    }

    /// Does what a tap on *OK* does: runs the button's action, and takes the
    /// alert down. UIKit has no public way to tap an alert's button.
    func pressOK(on title: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        await settle(until: "the alert is up: \(title)", sourceLocation: sourceLocation) { shownAlert?.title == title }
        let alert = try #require(shownAlert, sourceLocation: sourceLocation)
        let action = try #require(alert.actions.first { $0.title == "OK" }, sourceLocation: sourceLocation)
        try #require(action.responds(to: NSSelectorFromString("handler")), sourceLocation: sourceLocation)
        let handler = try #require(action.value(forKey: "handler"), sourceLocation: sourceLocation)
        unsafeBitCast(handler as AnyObject, to: Handler.self)(action)
        alert.dismiss(animated: false)
        await settle(until: "the alert is gone: \(title)", sourceLocation: sourceLocation) {
            alert.viewIfLoaded?.window == nil
        }
    }
}
