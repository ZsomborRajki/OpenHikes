//
//  RecordingStartFollow.swift
//  OpenHikes
//
//  Has the map follow a recording that begins while its screen is on top: that
//  screen can be open before there is one, and does not appear again.
//
//  Beside the sheet's stack and not on the screen, because a screen with
//  another over it can hear of the start only on the way back, and would then
//  take the map from the hiker.
//

import SwiftUI

struct RecordingStartFollow: ViewModifier {
    var recorder: HikeRecorder
    var presentation: SheetPresentation
    var mapController: MapController

    func body(content: Content) -> some View {
        content
            .onChange(of: recorder.sessionStartedAt) { _, startedAt in
                if startedAt != nil, presentation.isRecordingPresented { mapController.followUser() }
            }
    }
}
