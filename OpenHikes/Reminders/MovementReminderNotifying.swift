//
//  MovementReminderNotifying.swift
//  OpenHikes
//
//  The seam between the app's reminder policy and `UserNotifications`, which a
//  hosted test cannot exercise: permission is whatever the simulator was told
//  once, and a posted banner leaves nothing to read.
//

import Foundation

/// What the reminder policies need of the notification centre.
@MainActor
protocol MovementReminderNotifying: AnyObject {
    /// Whether a reminder may be posted, asking the hiker if they have not been
    /// asked yet.
    func authorize() async -> Bool

    /// The same answer as ``authorize()``, never prompting. A question still
    /// open is a no: a failed request leaves it open, and a banner posted on it
    /// is never shown.
    func canPost() async -> Bool

    /// Puts one reminder on the hiker's screen, in place of any earlier one of
    /// its kind. `false` means nothing was shown, so the caller must not count
    /// it as said.
    @discardableResult func post(_ reminder: MovementReminder) async -> Bool

    /// Takes a reminder down, pending or already delivered.
    func withdraw(_ kind: MovementReminderKind)
}
