//
//  QuickActionWalkAlert.swift
//  OpenHikes
//
//  What a request to record asks while a trail is being walked and no button
//  has: the Home Screen's *Record a Hike*, or a press that had the walk read.
//  The record button's question and its words, in an alert because the
//  button's menu opens only from a tap on the button.
//
//  Presented with what the map's controls open, since a place card can be up
//  when the app comes forward — see ``MapControlModals``.
//

import SwiftUI

extension View {
    /// Presents the question from `presenter` — the map sheet's contents, or
    /// a place card over them.
    func quickActionWalkAlert(
        _ modals: MapControlModals,
        from presenter: MapControlModals.Presenter,
        model: OpenHikesModel
    ) -> some View {
        modifier(QuickActionWalkAlert(
            modals: modals,
            presenter: presenter,
            session: model.walkSession,
            entry: model.recordingEntry
        ))
    }
}

/// A modifier so that its own body, and nothing above it, reads the question
/// and builds the binding that reads it again — see
/// ``MapControlModals/binding(_:for:)``.
private struct QuickActionWalkAlert: ViewModifier {
    let modals: MapControlModals
    let presenter: MapControlModals.Presenter
    let session: TrailWalkSession
    @Bindable var entry: RecordingEntry

    func body(content: Content) -> some View {
        content
            .photoGalleryGivesWay(while: entry.walkAskedAbout != nil)
            // A fix can raise the walk's own question while this one is up,
            // and it would wait behind it to ask much the same.
            .onChange(of: session.offTrailQuestion != nil) { _, isAsked in
                if isAsked { entry.walkAskedAbout = nil }
            }
            .alert(
                "Record a Hike",
                isPresented: modals.binding($entry.walkAskedAbout.isPresent(), for: presenter),
                presenting: entry.walkAskedAbout
            ) { asked in
                Button("End Hike and Record") { entry.endAskedWalkAndRecord(asked) }
                Button("Cancel", role: .cancel) { /* the walk goes on */ }
            } message: { asked in
                Text("End your hike on \(asked.trail) and start recording?")
            }
    }
}
