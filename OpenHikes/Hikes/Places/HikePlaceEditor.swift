//
//  HikePlaceEditor.swift
//  OpenHikes
//
//  Naming, kinding and describing a place the hiker made: see
//  ``TrailPlace/isHikersOwn``. ``HikePlaceAdder`` asks the same of a new one.
//
//  The form's body never reads the draft, which changes with every keystroke:
//  each field is a view that makes its own binding.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

struct HikePlaceEditor: View {
    let draft: HikePlaceDraft
    /// Kept by the sheet, with ``draft`` in it: see ``HikePlaceEditSession``.
    let session: HikePlaceEditSession
    /// Saves the change. The form closes only once it has been kept.
    let onSave: (HikePlaceDraft) throws(HikePlaceRefusal) -> Void

    /// Set when *Save* was refused. The form stays up as the hiker left it, so
    /// *Save* again is the retry. Not the session's, because a turn takes the
    /// alert down and writes `nil` back.
    @State private var refusal: HikePlaceRefusal?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HikePlaceEditorNameField(draft: draft)
                    HikePlaceEditorKindPicker(draft: draft)
                }
                Section("Note") {
                    HikePlaceEditorNoteField(draft: draft)
                }
            }
            .navigationTitle("Edit Place")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DismissButton(role: .cancel)
                        .accessibilityIdentifier("hike-place-edit-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    RoleButton(.confirm, title: "Save") {
                        do throws(HikePlaceRefusal) {
                            try onSave(draft)
                            session.edit = nil
                        } catch {
                            refusal = error
                        }
                    }
                    .accessibilityIdentifier("hike-place-save")
                }
            }
            .hikePlaceRefusalAlert($refusal)
        }
    }
}

private struct HikePlaceEditorNameField: View {
    @Bindable var draft: HikePlaceDraft

    var body: some View {
        TextField("Name", text: $draft.name, prompt: Text(TrailPlace.unnamedName(for: draft.symbol)))
            .accessibilityIdentifier("hike-place-name-field")
    }
}

private struct HikePlaceEditorKindPicker: View {
    @Bindable var draft: HikePlaceDraft

    var body: some View {
        TrailPlaceKindPicker(selection: $draft.symbol)
    }
}

private struct HikePlaceEditorNoteField: View {
    @Bindable var draft: HikePlaceDraft

    var body: some View {
        TextField("What is worth knowing here", text: $draft.note, axis: .vertical)
            .lineLimit(3...8)
            .accessibilityIdentifier("hike-place-note-field")
    }
}
