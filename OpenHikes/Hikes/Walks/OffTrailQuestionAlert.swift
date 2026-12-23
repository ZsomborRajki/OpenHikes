//
//  OffTrailQuestionAlert.swift
//  OpenHikes
//
//  The alert that asks a hiker who has left the trail they are walking
//  whether to go on following it or to record instead — see
//  ``OffTrailQuestion`` for when it is asked.
//
//  Titled as the banner beside it is, so the two read as the one event they
//  are. *Keep Following* is the answer that changes nothing, and so the
//  cancel: the walk goes on, the trail stays selected, and this departure is
//  not asked about again. *Record Instead* is ``RecordingEntry/recordInsteadOfWalk()``.
//
//  A *Record Instead* that could not be done puts the question up again,
//  saying so, rather than the map's refused-End alert: that one would advise
//  End, which carries nothing, and would take a place card down to come up.
//
//  Only an answer puts the question away. It is raised with the phone in a
//  pocket as often as in a hand, and has to be there when the app is next
//  looked at: measured on a `--ui-testing` launch, one raised under the
//  system's location prompt was put up once the prompt was answered. SwiftUI
//  lowers the flag whenever the alert comes down, and a button is not the
//  only thing that could bring one down — the place card presenting it can
//  be closed from under it — which would not be the hiker saying *Keep
//  Following*. So the flag's setter does nothing, each button puts the
//  question away itself, and a question left standing is still there for
//  whichever presenter is in front.
//
//  Presented with what the map's controls open — see ``MapControlModals`` —
//  although no control opens it: a fix raises it, at any moment, and a place
//  card can be up over the map sheet at that moment as easily as when a
//  control is tapped. Attached to the map sheet's contents alone it would
//  take the card down to come up.
//

import SwiftUI

extension View {
    /// Presents the walk's off-trail question from `presenter` — the map
    /// sheet's contents, or a place card over them.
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

/// A modifier so that its own body, and nothing above it, reads the question
/// and builds the binding that reads it again — see ``LocationAccessPrompt``.
private struct OffTrailQuestionAlert: ViewModifier {
    let modals: MapControlModals
    let presenter: MapControlModals.Presenter
    let session: TrailWalkSession
    let entry: RecordingEntry

    /// Which of the two alerts the question goes up in. Swapped by every
    /// *Record Instead*, so that the question asked again when it could not
    /// be done comes up in the other one: it is put away and asked again
    /// within one update, and an alert whose flag goes from up to up again
    /// presents nothing — measured, by `MapScreenAlertUITests`.
    @State private var asksInSecond = false

    /// Up while the question stands and `second` is the alert it goes up in.
    /// The setter does nothing: each button puts the question away itself,
    /// and nothing else may — see the file header.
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
            // Answered now, before the walk has been handed over: the
            // hand-off reads the walk's line first, and the question must
            // not be standing while it does.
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
