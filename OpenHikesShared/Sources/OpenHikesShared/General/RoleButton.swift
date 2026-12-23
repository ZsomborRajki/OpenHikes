//
//  RoleButton.swift
//  OpenHikesShared
//
//  A close, cancel or confirm button that the system draws where it can, and
//  that says what it does where it cannot. Below iOS 26 and watchOS 26 there
//  is no role-only button and no `.close` or `.confirm` role, so this draws
//  the word, or the role's glyph where only a glyph fits.
//

import SwiftUI

/// A modifier applied from the outside, such as an identifier or
/// `disabled(_:)`, lands on the button underneath.
public struct RoleButton: View {
    /// What the button does, which is all the system needs to draw one.
    public enum Role: Sendable {
        /// Abandons what the screen holds — a typed name, a choice of tracks.
        case cancel
        /// Leaves a screen that has nothing to lose.
        case close
        /// Does what the screen is for: saves, adds, sends.
        case confirm
    }

    private let role: Role
    private let title: LocalizedStringResource
    private let isIconOnly: Bool
    private let action: () -> Void

    /// - Parameters:
    ///   - title: The word below 26, and what VoiceOver says for the glyph
    ///     there. Defaults to *Cancel*, or *Done* for the other two. Pass the
    ///     screen's own verb for a confirmation, such as *Save*, because
    ///     *Done* over an unsaved form promises the wrong thing.
    ///   - isIconOnly: Draws the glyph alone on every release, for a pill or a
    ///     notice.
    public init(
        _ role: Role,
        title: LocalizedStringResource? = nil,
        isIconOnly: Bool = false,
        action: @escaping () -> Void
    ) {
        self.role = role
        self.title = title ?? role.defaultTitle
        self.isIconOnly = isIconOnly
        self.action = action
    }

    public var body: some View {
        if #available(iOS 26.0, macOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            if isIconOnly {
                Button(role: role.systemRole, action: action)
                    .labelStyle(.iconOnly)
            } else {
                Button(role: role.systemRole, action: action)
            }
        } else if isIconOnly {
            Button(role: role.earlierRole, action: action) {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: role.glyph)
                }
            }
            .labelStyle(.iconOnly)
        } else {
            Button(role: role.earlierRole, action: action) {
                Text(title)
            }
        }
    }
}

extension RoleButton.Role {
    @available(iOS 26.0, macOS 26.0, watchOS 26.0, visionOS 26.0, *) var systemRole: ButtonRole {
        switch self {
        case .cancel: .cancel
        case .close: .close
        case .confirm: .confirm
        }
    }

    /// The nearest role that existed before 26: only cancelling had one.
    var earlierRole: ButtonRole? {
        switch self {
        case .cancel: .cancel
        case .close, .confirm: nil
        }
    }

    /// The glyph iOS 26 draws for the role.
    var glyph: String {
        switch self {
        case .cancel, .close: "xmark"
        case .confirm: "checkmark"
        }
    }

    var defaultTitle: LocalizedStringResource {
        switch self {
        case .cancel: "Cancel"
        case .close, .confirm: "Done"
        }
    }
}
