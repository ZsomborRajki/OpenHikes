//
//  CommunityShareField.swift
//  OpenHikes
//
//  A text field of the share form over a hike that can change while the form is
//  open: another device can rename it, or write its notes.
//

import SwiftUI

/// What the field says, and whether that is the hiker's or still the hike's.
nonisolated struct CommunityShareField {
    var text: String
    /// What the field last took from the hike. `nil` once the hiker's text has
    /// gone onto it, after which typing the old text again is a change too.
    private var taken: String?

    init(_ hikeText: String) {
        text = hikeText
        taken = hikeText
    }

    /// Whether the hiker has changed the text. The space the keyboard leaves
    /// after a word it completes is no change.
    var isChanged: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            != taken?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The field with what the hike says now, or `nil` when it stays as it is.
    func following(_ hikeText: String) -> Self? {
        isChanged || taken == hikeText ? nil : Self(hikeText)
    }

    /// Says that the hike has the text now. A field the hiker has not changed
    /// goes on following the hike, although a share wrote it there.
    mutating func wasCommitted() {
        taken = isChanged ? nil : text
    }
}

extension View {
    /// Keeps a field the hiker has not changed on what the hike says.
    ///
    /// - Parameters:
    ///   - hikeText: Read in the modifier's own body, so that a change of the
    ///     hike draws the form again only when a field takes it.
    ///   - isSending: Holds the field, which shows what is being uploaded.
    func follows(
        _ hikeText: @escaping () -> String,
        in field: Binding<CommunityShareField>,
        isSending: Bool
    ) -> some View {
        modifier(CommunityShareFieldFollowing(hikeText: hikeText, field: field, isSending: isSending))
    }
}

private struct CommunityShareFieldFollowing: ViewModifier {
    let hikeText: () -> String
    @Binding var field: CommunityShareField
    let isSending: Bool
    /// Text must not change under the caret, so a field in use waits until it
    /// is left.
    @FocusState private var isFocused: Bool

    private var isHeld: Bool { isFocused || isSending }

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            // Initially too, for a change that came while the row was scrolled
            // away.
            .onChange(of: hikeText(), initial: true, follow)
            .onChange(of: isHeld, follow)
    }

    private func follow() {
        guard !isHeld, let followed = field.following(hikeText()) else { return }
        field = followed
    }
}
