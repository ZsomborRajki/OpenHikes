//
//  Dismissal.swift
//  OpenHikes
//
//  The two ways a screen closes itself, each as its own boundary: a button
//  that dismisses, and a condition that does.
//
//  A screen must not declare `@Environment(\.dismiss)` itself: SwiftUI hands
//  out a new action on every presentation pass, and a scene-phase transition
//  drives several, each of which would re-run the whole screen. See *Render
//  isolation, in practice* in the repository instructions.
//

import OpenHikesShared
import SwiftUI

/// A button that closes the presentation it is in. `.close` is for a screen
/// that has nothing to lose, `.cancel` for one that abandons what was typed
/// into it.
///
/// It goes straight in the toolbar. `Button { dismiss() }` written there would
/// read the environment in the screen's body, because a `.toolbar` closure is
/// inlined into it. An identifier applied from the outside lands on the button
/// underneath.
///
/// `before` is the work a screen does on the way out, run ahead of the
/// dismissal.
struct DismissButton: View {
    private let role: RoleButton.Role
    private let before: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    init(role: RoleButton.Role = .close, before: (() -> Void)? = nil) {
        self.role = role
        self.before = before
    }

    var body: some View {
        RoleButton(role) {
            before?()
            dismiss()
        }
    }
}

/// Dismisses the presentation the moment it appears, for the branch of a
/// `body` that finds what it was opened for gone.
struct DismissOnAppear: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Color.clear.onAppear { dismiss() }
    }
}

/// Closes the presentation the moment `condition` becomes true.
private struct DismissWhen: ViewModifier {
    let condition: Bool

    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.onChange(of: condition) { _, met in
            if met { dismiss() }
        }
    }
}

/// Closes the presentation, then hands the screen what it asked for, the
/// moment `exit` becomes non-`nil`.
private struct DismissThen<Exit: Equatable>: ViewModifier {
    let exit: Exit?
    let then: (Exit) -> Void

    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.onChange(of: exit) { _, exit in
            guard let exit else { return }
            dismiss()
            then(exit)
        }
    }
}

extension View {
    /// Closes this presentation, and then runs `then` with the value, once
    /// `exit` is set: for a screen that must be gone before the next thing
    /// happens.
    func dismiss<Exit: Equatable>(after exit: Exit?, then: @escaping (Exit) -> Void) -> some View {
        modifier(DismissThen(exit: exit, then: then))
    }

    /// Closes this presentation the first time `condition` becomes true, and
    /// never on the initial value.
    func dismiss(when condition: Bool) -> some View {
        modifier(DismissWhen(condition: condition))
    }
}
