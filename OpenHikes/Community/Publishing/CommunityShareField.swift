//
//  CommunityShareField.swift
//  OpenHikes
//
//  A text field of the share form over a hike that can change while the form is
//  open: another device can rename it, or write its notes.
//

import OpenHikesData
import SwiftUI

/// What the field says, and whether that is the hiker's or still the hike's.
nonisolated struct CommunityShareField {
    var text: String
    /// What the field last took from the hike. `nil` once the hiker's text has
    /// been written there, after which typing the old text again is a change
    /// too.
    private var taken: String?
    private let bound: TextBound

    init(_ hikeText: String, bound: TextBound) {
        text = hikeText
        taken = hikeText
        self.bound = bound
    }

    /// Whether the hiker has changed the text. Compared as the hike stores it,
    /// because the keyboard leaves a space after a word it completes.
    var isChanged: Bool {
        guard let taken else { return true }
        return BoundedText.bounded(text, to: bound) != BoundedText.bounded(taken, to: bound)
    }

    /// The field with what the hike says now, or `nil` when it stays as it is.
    func following(_ hikeText: String) -> Self? {
        guard !isChanged, taken != hikeText else { return nil }
        return Self(hikeText, bound: bound)
    }

    /// Says that the text has been written to the hike.
    mutating func wasWritten() {
        taken = nil
    }
}

extension View {
    /// Keeps a field the hiker has not changed on what the hike says.
    ///
    /// - Parameter hikeText: Read in the modifier's own body, so that the form
    ///   is not drawn again with every change of the hike.
    func follows(_ hikeText: @escaping () -> String, in field: Binding<CommunityShareField>) -> some View {
        modifier(CommunityShareFieldFollowing(hikeText: hikeText, field: field))
    }
}

private struct CommunityShareFieldFollowing: ViewModifier {
    let hikeText: () -> String
    @Binding var field: CommunityShareField
    /// Text must not change under the caret, so a field in use waits until it
    /// is left.
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            // Initially too, for a change that came while the row was scrolled
            // away.
            .onChange(of: hikeText(), initial: true, follow)
            .onChange(of: isFocused, follow)
    }

    private func follow() {
        guard !isFocused, let followed = field.following(hikeText()) else { return }
        field = followed
    }
}
