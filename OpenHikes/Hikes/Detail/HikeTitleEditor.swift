//
//  HikeTitleEditor.swift
//  OpenHikes
//
//  The hike's name at the top of its card, and the field that renames it in
//  place.
//

import OpenHikesData
import SwiftUI

/// A view of its own, because the body that makes the field's binding runs on
/// every keystroke (`HikeTitleEditorIsolationTests`): in the card that would
/// be the whole card. The focus is here too, because a `@FocusState` runs the
/// view that declares it whenever the keyboard comes or goes.
struct HikeTitleEditor: View {
    let hike: Hike
    @Bindable var interaction: HikeDetailInteraction

    /// Raised from the field's `onAppear`, not from *Rename*: focus asked for
    /// before the field exists is dropped.
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        if interaction.isEditingTitle {
            TextField(hike.title, text: $interaction.titleDraft)
                .accessibilityLabel("Hike name")
                .accessibilityIdentifier("hike-title-field")
                .focused($isFieldFocused)
                .onAppear { isFieldFocused = true }
                // No keyboard toolbar: one that comes and goes with this field
                // keeps the app from ever reporting itself idle, and each
                // gesture of a UI test then waits a minute. The return key
                // confirms.
                .submitLabel(.done)
                .onSubmit(commit)
        } else {
            Text(hike.displayTitle)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func commit() {
        hike.customName = HikeTitle.bounded(interaction.titleDraft)
        isFieldFocused = false
        interaction.isEditingTitle = false
    }
}
