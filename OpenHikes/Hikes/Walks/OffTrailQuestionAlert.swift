//
//  OffTrailQuestionAlert.swift
//  OpenHikes
//
//  The alert that asks a hiker who has left the trail whether to go on
//  following it or to record instead (``OffTrailQuestion``).
//
//  A *Record Instead* that could not be done puts the question up again,
//  saying so, rather than the map's refused-End alert, which would advise End
//  and carry nothing over.
//
//  Only an answer puts the question away. SwiftUI lowers the flag whenever
//  the alert comes down, and closing the place card that presents it does
//  that too. So the flag's setter does nothing and each button puts the
//  question away itself; one left standing is there for whichever presenter
//  is in front.
//
//  Presented with what the map's controls open (``MapControlModals``),
//  because a fix can raise it while a place card is up. Attached to the map
//  sheet's contents alone it would take the card down to come up.
//

import SwiftUI

extension View {
    func offTrailQuestionAlert(
        _ modals: MapControlModals,
        from presenter: MapControlModals.Presenter,
        model: OpenHikesModel
    ) -> some View {
        modifier(
            OffTrailQuestionAlert(
                modals: modals,
                presenter: presenter,
                session: model.walkSession,
                entry: model.recordingEntry
            )
        )
    }
}

/// A modifier so that its own body, and nothing above it, reads the question.
private struct OffTrailQuestionAlert: ViewModifier {
    let modals: MapControlModals
    let presenter: MapControlModals.Presenter
    let session: TrailWalkSession
    let entry: RecordingEntry

    /// Which of the two alerts the question goes up in, swapped by every
    /// *Record Instead*: the question can be put away and asked again within
    /// one update, and an alert whose flag goes from up to up again presents
    /// nothing.
    @State private var asksInSecond = false

    /// The setter does nothing: see the file header.
    private func isAsked(inSecond second: Bool) -> Binding<Bool> {
        Binding(
            get: { session.offTrailQuestion != nil && asksInSecond == second },
            set: { _ in /* only an answer puts the question away */ }
        )
    }

    func body(content: Content) -> some View {
        content
            .photoGalleryGivesWay(while: session.offTrailQuestion != nil)
            .alert(
                "Off the trail",
                isPresented: modals.binding(isAsked(inSecond: false), for: presenter),
                presenting: session.offTrailQuestion
            ) { _ in
                answers
            } message: { question in
                message(question)
            }
            .alert(
                "Off the trail",
                isPresented: modals.binding(isAsked(inSecond: true), for: presenter),
                presenting: session.offTrailQuestion
            ) { _ in
                answers
            } message: { question in
                message(question)
            }
    }

    @ViewBuilder private var answers: some View {
        Button("Record Instead") {
            // Before the hand-off, which reads the walk's line first: the
            // question must not be standing while it does.
            session.withdrawOffTrailQuestion()
            asksInSecond.toggle()
            entry.recordInsteadOfWalk()
        }
        Button("Keep Following", role: .cancel) { session.withdrawOffTrailQuestion() }
    }

    private func message(_ question: OffTrailQuestion) -> Text {
        if question.handOffFailed {
            Text(
                """
                OpenHikes couldn’t start a recording with what you’ve hiked so far, so you’re still following \
                \(question.trailTitle). Try again, or keep following it.
                """
            )
        } else {
            Text(
                """
                You’ve left \(question.trailTitle). Keep following it, or record your own hike instead? A recording \
                starts with what you’ve hiked so far.
                """
            )
        }
    }
}
