//
//  WhileWalking.swift
//  OpenHikes
//
//  Something a hike's screen shows only while that hike is being walked.
//

import SwiftUI

/// Draws `content` only while `session` holds a walk of `hikeID`, following
/// or paused. A view of its own because ``HikeDetailView``'s body must never
/// read the session.
struct WhileWalking<Content: View>: View {
    let hikeID: UUID
    let session: TrailWalkSession
    @ViewBuilder let content: Content

    var body: some View {
        if session.isWalking(hikeID) {
            content
        }
    }
}
