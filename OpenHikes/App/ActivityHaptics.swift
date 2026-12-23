//
//  ActivityHaptics.swift
//  OpenHikes
//
//  What a recording and a walk feel like, on whatever screen is up. They stand
//  at the root, in `OpenHikesView`'s background, because
//  ``MapActivityCapsule`` pauses, resumes and stops either from any screen.
//

import SwiftUI

/// The recording's and the walk's phase haptics, drawing nothing. Each reads
/// its own phase in its own body — see ``RecordingHaptics`` and
/// ``WalkPhaseHaptics`` — so neither this nor the root reads one.
struct ActivityHaptics: View {
    let recorder: HikeRecorder
    let walk: TrailWalkSession

    var body: some View {
        RecordingHaptics(recorder: recorder)
        WalkPhaseHaptics(session: walk)
    }
}
