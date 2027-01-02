//
//  CommunityButtonSession.swift
//  OpenHikes
//
//  What the community button waits for: the answer of either check, and the
//  form for photographs whose trail has to be looked up.
//
//  Kept by ``HikeDetailInteraction``, one a hike. *History* takes the button
//  away while a request is out, and another hike can be opened in this one's
//  place, where *Reset* would forget the wrong upload.
//

import Observation
import OpenHikesData
import SwiftData

@Observable
final class CommunityButtonSession {
    /// Non-`nil` while its alert is up.
    var answer: CommunityLivenessAnswer?
    /// Apart from the form a tap opens, because it can come while that one is
    /// up: in its place it would take it down with what was typed in it, and
    /// here SwiftUI holds it until that one is closed.
    var form: CommunityButtonForm?
    @ObservationIgnored private var isLookingUp = false
    @ObservationIgnored private var hasLookedForSecondCopy = false

    /// One lookup at a time: a second tap's, coming back with another form,
    /// would take down the one the first has opened.
    func finishPhotos(
        ofRetread hike: Hike,
        in context: ModelContext,
        lookUp: @MainActor (Hike, ModelContext) async -> CommunityButtonForm
            = CommunityButtonForm.finishingPhotos(ofRetread:in:)
    ) async {
        guard !isLookingUp else { return }
        isLookingUp = true
        form = await lookUp(hike, context)
        isLookingUp = false
    }

    /// Takes up a copy of this device's that the hike does not name, as one
    /// reset on another device does not: nothing told that device of it.
    ///
    /// Once an opening, because the button's task runs again at every pop. No
    /// request where this device sent no such copy, and silence about a failure,
    /// which leaves the question for the next opening.
    func lookForSecondCopy(of hike: Hike, transport: any CommunityPublishing) async {
        guard !hasLookedForSecondCopy, CommunityUploadKind.route.state(of: hike) == .notShared else { return }
        _ = try? await CommunitySecondCopy.takeUp(on: hike, insteadOf: nil, transport: transport)
        // A screen pushed meanwhile cancels the request.
        hasLookedForSecondCopy = !Task.isCancelled
    }
}
