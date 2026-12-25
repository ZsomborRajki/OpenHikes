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
}
