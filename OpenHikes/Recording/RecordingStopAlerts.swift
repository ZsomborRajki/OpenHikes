//
//  RecordingStopAlerts.swift
//  OpenHikes
//
//  The Stop question, put up: the name alert, and the discard alert that
//  follows it. See ``RecordingStopQuestion``.
//
//  Presented through ``MapControlModals``, because the map's capsule has a
//  Stop: a place card can be up when it is tapped, and an alert put up from
//  under the card takes the card down.
//
//  The discard question is an alert, never a dialog: a `confirmationDialog`
//  raised from an alert's button is never presented (measured on iOS 27.2).

import SwiftUI

extension View {
    /// Presents the Stop question from `presenter` — the map sheet's
    /// contents, or a place card over them.
    func recordingStopAlerts(
        _ modals: MapControlModals,
        from presenter: MapControlModals.Presenter,
        question: RecordingStopQuestion
    ) -> some View {
        modifier(RecordingStopAlerts(modals: modals, presenter: presenter, question: question))
    }
}

/// A modifier so that its own body, and nothing above it, reads the question
/// and builds the bindings that read it again — see
/// ``MapControlModals/binding(_:for:)``.
private struct RecordingStopAlerts: ViewModifier {
    let modals: MapControlModals
    let presenter: MapControlModals.Presenter
    @Bindable var question: RecordingStopQuestion

    func body(content: Content) -> some View {
        content
            .photoGalleryGivesWay(while: question.isAskingName || question.isConfirmingDiscard)
            .alert("Name Your Hike", isPresented: modals.binding($question.isAskingName, for: presenter)) {
                // The placeholder too, because a hiker who clears the field
                // and saves still gets the offered name.
                TextField(
                    question.offeredTitle ?? String(localized: "Hike name"),
                    text: $question.nameDraft
                )
                Button("Save") {
                    Task { await question.save() }
                }
                // Beside the ending that keeps the walk, so that throwing one
                // away does not take a pause first. It still asks.
                Button("Discard Recording", role: .destructive) {
                    question.discardInstead()
                }
                Button("Keep Recording", role: .cancel) { /* no-op */ }
            } message: {
                Text("Save the hike under this name, or type another.")
            }
            .alert(
                question.couldNotRead
                    ? String(localized: "Your recording can’t be read right now.")
                    : String(localized: "Discard this recording?"),
                isPresented: modals.binding($question.isConfirmingDiscard, for: presenter)
            ) {
                Button("Discard Recording", role: .destructive) {
                    Task { await question.discard() }
                }
                if question.couldNotRead {
                    Button("Keep Recording", role: .cancel) { /* no-op */ }
                } else {
                    Button("Cancel", role: .cancel) { /* no-op */ }
                }
            } message: {
                if question.couldNotRead {
                    Text(
                        """
                        Keep recording and try again in a moment. \
                        The recorded track cannot be recovered after it is discarded.
                        """
                    )
                } else {
                    Text("The recorded track cannot be recovered after it is discarded.")
                }
            }
            // Selected through the field itself, because an alert ignores a
            // `selection:` binding: see ``AlertTextSelection``. Only by the
            // presenter that put the alert up.
            .selectsAlertText(
                question.offeredTitle,
                while: question.isAskingName && modals.isPresenter(presenter)
            )
    }
}
