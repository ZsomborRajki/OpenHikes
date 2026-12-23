//
//  CommunityMailPhase.swift
//  OpenHikes
//
//  The trip a mailed request makes from form to handoff, for both sheets that
//  mail the reviewer: ``CommunityReportSheet`` and
//  ``CommunityWithdrawalSheet``.
//

import SwiftUI

/// Where a mailed request is on the trip from form to handoff.
///
/// Not a one-way trip: both outcomes lead back to ``editing``, since neither
/// is evidence that the request got anywhere.
///
/// There is no *sent*: what the app can observe is whether something opened
/// the `mailto:`, and that is `handedOff` — see ``CommunityReportSheet``'s
/// header for why the Boolean behind it does not support the stronger claim.
enum CommunityMailPhase: Equatable {
    /// Filling the form in.
    case editing
    /// Something opened the `mailto:`. Whether it composed anything is not
    /// knowable from here.
    case handedOff
    /// Nothing opened the `mailto:` at all.
    case noMailApp

    /// Opens the composed mail, and hands `move` the phase that follows.
    ///
    /// A `mailto:` that cannot even be *formed* takes the same outcome as one
    /// nothing opened: both leave the hiker holding a message with nowhere to
    /// put it, and the screen offers the same copyable text either way.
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
