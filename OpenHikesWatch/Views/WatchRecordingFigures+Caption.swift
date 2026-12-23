//
//  WatchRecordingFigures+Caption.swift
//  OpenHikesWatch
//
//  What each figure on the recording screen is called: see
//  ``WatchRecordingFigures/Caption`` for why the words are here.
//
//  Two sets, because a tile has room for less than VoiceOver should say: "Avg
//  Speed" is spoken "Average Speed" (*Settled decisions* in `AGENTS.md`).
//

import OpenHikesShared
import SwiftUI

extension WatchRecordingFigures.Caption {
    var label: LocalizedStringKey {
        switch self {
        case .distance: "Distance"
        case .climb: "Climb"
        case .averageSpeed: "Avg Speed"
        case .heartRate: "Heart"
        }
    }

    /// The words VoiceOver reads the figure by: ``label``, except where the
    /// tile shortens it.
    var spokenLabel: LocalizedStringKey {
        switch self {
        case .averageSpeed: "Average Speed"
        case .distance, .climb, .heartRate: label
        }
    }
}
