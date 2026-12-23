//
//  CommunityMailPhase.swift
//  OpenHikes
//
//  The trip a mailed request makes from form to handoff, for
//  ``CommunityReportSheet`` and ``CommunityWithdrawalSheet``.
//

import SwiftUI

/// Where a mailed request is on the trip from form to handoff. Both outcomes
/// lead back to ``editing``.
///
/// There is no *sent*, because the app only learns whether something opened the
/// `mailto:` (see ``CommunityReportSheet``'s header).
enum CommunityMailPhase: Equatable {
    /// Filling the form in.
    case editing
    /// Something opened the `mailto:`. Whether it composed anything cannot be
    /// known from here.
    case handedOff
    /// Nothing opened the `mailto:` at all.
    case noMailApp

    /// Opens the composed mail, and hands `move` the phase that follows. A
    /// `mailto:` that cannot be *formed* counts as one nothing opened.
    static func send(
        _ mailURL: URL?,
        through openURL: OpenURLAction,
        then move: @escaping (Self) -> Void
    ) {
        guard let mailURL else {
            move(.noMailApp)
            return
        }
        openURL(mailURL) { accepted in
            move(accepted ? .handedOff : .noMailApp)
        }
    }
}
