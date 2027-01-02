//
//  WalkEndQuestion.swift
//  OpenHikes
//
//  The one question an End asks, whichever End was tapped, and the alert that
//  says so when the store would not let the walk go. It is on the model
//  because End is in two places: the bar of the walked trail's own screen, and
//  the map's capsule (``MapActivityCapsule``). A walk that finishes its trail
//  with no End tapped goes out from here too, by the same feed.
//
//  An alert and not a dialog: the capsule is on the map, and a dialog
//  presented from the map sheet's contents has nothing on screen to stand
//  against. The refusal follows it as an alert too, which an alert's button
//  can raise.
//

import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import os
import SwiftUI

/// Which walk a question is about, by its trail and its start, so that its
/// answer ends that walk and not one that has replaced it.
struct WalkIdentity: Equatable {
    let hikeID: UUID
    let startedAt: Date
}

extension TrailWalkSession {
    var walkIdentity: WalkIdentity? {
        record.map { WalkIdentity(hikeID: $0.hikeID, startedAt: $0.startedAt) }
    }
}

@MainActor
@Observable
final class WalkEndQuestion {
    private let session: TrailWalkSession
    private let endings: EventFeed<ActivityEnding>
    /// `nil` for a launch that asks for no rating: see ``AppReviewPrompt``.
    private let review: AppReviewPrompt?
    private let feel: (HapticMoment) -> Void

    var isAsking = false
    /// Whether the store refused the last End, which leaves the walk under
    /// way. Without it a refusal would read as a walk too short to keep.
    var isRefused = false
    /// The phase a Pause or Resume asked for, and the store refused: see
    /// ``TrailWalkSession/togglePhase(from:)``.
    var refusedPhase: TrailWalkPhase?
    /// The walk the question was asked about. The capsule can ask on another
    /// hike's screen, and while the alert is up a matched fix can end that
    /// walk and start one along the trail on screen, which *End* must not end.
    @ObservationIgnored private var askedWalk: WalkIdentity?
    /// The record of the walk asked about, when it finished its trail while the
    /// question was up. Told by the answer: see ``end()`` and ``keepWalking()``.
    @ObservationIgnored private var finishedWhileAsking: (hikeID: UUID, walkID: UUID)?

    /// - Parameter feel: How an end is felt, for a suite to count.
    init(
        session: TrailWalkSession,
        endings: EventFeed<ActivityEnding>,
        review: AppReviewPrompt? = nil,
        feel: @escaping (HapticMoment) -> Void = { $0.play() }
    ) {
        self.session = session
        self.endings = endings
        self.review = review
        self.feel = feel
    }

    func ask() {
        guard session.phase != nil else { return }
        askedWalk = session.walkIdentity
        finishedWhileAsking = nil
        isAsking = true
    }

    func togglePhase() {
        guard let phase = session.phase else { return }
        refusedPhase = session.togglePhase(from: phase)
    }

    /// The one End that can finish a trail short of its last metres, and so
    /// the one that asks for the rating prompt when it covered the trail: see
    /// ``AppReviewPolicy``.
    func end() {
        if let finishedWhileAsking {
            self.finishedWhileAsking = nil
            endings.send(.walkKept(hikeID: finishedWhileAsking.hikeID, walkID: finishedWhileAsking.walkID))
            return
        }
        guard askedWalk != nil, session.walkIdentity == askedWalk else {
            Self.logger.notice("End's answer came after its walk ended; dropped")
            return
        }
        let end = session.end()
        // From the outcome, because the phase goes absent without saying how
        // the walk ended: see `WalkHaptics.swift`.
        feel(end.hapticMoment)
        switch end {
        case let .kept(walk):
            endings.send(.walkKept(hikeID: walk.hikeID, walkID: walk.id))
            review?.walkWasEndedAndSaved(walk)
        case .discarded: break
        case .refused: isRefused = true
        }
    }

    /// *Cancel*. A walk that finished its trail meanwhile cannot go on, and is
    /// told as one that finished with no question up.
    func keepWalking() {
        guard let finishedWhileAsking else { return }
        self.finishedWhileAsking = nil
        endings.send(.trailFinished(hikeID: finishedWhileAsking.hikeID, walkID: finishedWhileAsking.walkID))
    }

    /// To the whole foot, yard or meter. ``HikeFormat/length(_:locale:)`` rounds
    /// this limit to 350 ft or 100 yd, and a walk of 105 yd is not kept.
    static func message(locale: Locale = .autoupdatingCurrent) -> String {
        let limit = Measurement(value: TrailWalkPolicy.minimumCoverageMeters, unit: UnitLength.meters)
        let shortest = limit.formatted(
            .measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0)))
                .locale(locale)
        )
        return String(localized: "What it covered so far is kept as a record. A hike under \(shortest) is not.")
    }

    /// Every walk the session keeps comes here: see
    /// ``TrailWalkSession/walkWasKept``. Only one that reached its trail's end
    /// is told from here, because every other end has somebody who asked for it
    /// or happened long ago.
    func walkWasKept(_ walk: HikeWalk) {
        if walk.endReason == .reachedEnd {
            feel(TrailWalkEnd.kept(walk).hapticMoment)
            if isAsking, askedWalk == WalkIdentity(hikeID: walk.hikeID, startedAt: walk.startedAt) {
                finishedWhileAsking = (walk.hikeID, walk.id)
            } else {
                endings.send(.trailFinished(hikeID: walk.hikeID, walkID: walk.id))
            }
        }
        review?.walkWasKept(walk)
    }

    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailWalk")
}

extension View {
    /// Presents the End question, and the refusal that can follow it, from
    /// `presenter`.
    func walkEndAlerts(
        _ modals: MapControlModals,
        from presenter: MapControlModals.Presenter,
        question: WalkEndQuestion
    ) -> some View {
        modifier(WalkEndAlerts(modals: modals, presenter: presenter, question: question))
    }
}

/// A modifier so that its own body, and nothing above it, reads the question:
/// see ``MapControlModals/binding(_:for:)``.
private struct WalkEndAlerts: ViewModifier {
    let modals: MapControlModals
    let presenter: MapControlModals.Presenter
    @Bindable var question: WalkEndQuestion

    func body(content: Content) -> some View {
        content
            .photoGalleryGivesWay(while: question.isAsking)
            .alert("End this hike?", isPresented: modals.binding($question.isAsking, for: presenter)) {
                Button("End and Save Hike", role: .destructive) { question.end() }
                Button("Cancel", role: .cancel) { question.keepWalking() }
            } message: {
                Text(WalkEndQuestion.message())
            }
            .alert("Couldn’t end this hike", isPresented: modals.binding($question.isRefused, for: presenter)) {
                Button("OK", role: .cancel) { /* no-op */ }
            } message: {
                Text("Its record couldn’t be saved, so the hike is still under way. Try ending it again.")
            }
            .walkPhaseRefusalAlert(refusedPhase)
    }

    /// Up only while `presenter` is the one to put it up, as
    /// ``MapControlModals/binding(_:for:)`` gates a flag.
    private var refusedPhase: Binding<TrailWalkPhase?> {
        Binding(
            get: { modals.isPresenter(presenter) ? question.refusedPhase : nil },
            set: { question.refusedPhase = $0 }
        )
    }
}
