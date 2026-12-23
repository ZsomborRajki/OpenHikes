//
//  HikePlaceEditor.swift
//  OpenHikes
//
//  Naming, kinding and describing a place the hiker made: see
//  ``TrailPlace/isHikersOwn``. ``HikePlaceAdder`` asks the same of a new one.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

struct HikePlaceEditor: View {
    let place: TrailPlace
    /// Saves the change. The form closes only once it has been kept.
    let onSave: (_ name: String, _ symbol: TrailPlaceSymbol?, _ note: String) throws(HikePlaceRefusal) -> Void

    @State private var name = ""
    @State private var symbol: TrailPlaceSymbol?
    @State private var note = ""
    /// Set when *Save* was refused. The form stays up as the hiker left it, so
    /// *Save* again is the retry.
    @State private var refusal: HikePlaceRefusal?
    /// Set once the change has been kept, which closes the form.
    @State private var isSaved = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text(TrailPlace.unnamedName(for: symbol)))
                        .accessibilityIdentifier("hike-place-name-field")
                    TrailPlaceKindPicker(selection: $symbol)
                }
                Section("Note") {
                    TextField("What is worth knowing here", text: $note, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("hike-place-note-field")
                }
            }
            .navigationTitle("Edit Place")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DismissButton(role: .cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    RoleButton(.confirm, title: "Save") {
                        do throws(HikePlaceRefusal) {
                            try onSave(name, symbol, note)
                            isSaved = true
                        } catch {
                            refusal = error
                        }
                    }
                    .accessibilityIdentifier("hike-place-save")
                }
            }
            .hikePlaceRefusalAlert($refusal)
            .dismiss(when: isSaved)
        }
        .onAppear {
            name = place.name
            symbol = place.symbol
            note = place.note
        }
    }
}
