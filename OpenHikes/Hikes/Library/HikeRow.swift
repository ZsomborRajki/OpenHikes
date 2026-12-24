//
//  HikeRow.swift
//  OpenHikes
//
//  A hike's row, in the library and in search suggestions.
//
//  The badge's phase is read here, by the row, never by the list that builds
//  it. The list only decides *which* row is under way. The phase moves at the
//  first fix, at every pause and at every resume, and ``MapSheetHikes`` is the
//  costliest body in the app: reading it there would re-run the whole list for
//  one capsule.
//

import OpenHikesData
import SwiftUI

struct HikeRow: View {
    let hike: Hike
    var isSelected: Bool = false
    /// What is under way on this hike, if anything. This body reads its phase.
    var activity: HikeRowActivity?

    var body: some View {
        TrailListRow(
            title: hike.displayTitle,
            badge: activity?.status(of: hike),
            subtitle: hike.subtitle,
            spokenSubtitle: hike.spokenSubtitle,
            selectionTint: isSelected ? hike.tintOpaque : nil,
            identifier: "hike-row"
        ) {
            HikeRowMark(hike: hike)
        }
    }
}

/// A recording or a walk under way on a row's hike. Holds the recorder or the
/// walk session rather than its phase, so that the list building a row reads no
/// phase.
enum HikeRowActivity {
    case recording(HikeRecorder)
    /// A draft this recorder is not recording: one another device mirrored
    /// here, or one a launch has not recovered yet.
    case recordingElsewhere
    case walk(TrailWalkSession)

    /// `nil` when nothing is under way on `hike`.
    ///
    /// Reads the recorder's hike and the walked hike, and neither phase: a
    /// walk's `walkedHikeID` and `phase` are set and cleared together, so the
    /// hike alone says whether a walk is on it.
    init?(_ hike: Hike, recorder: HikeRecorder, walk: TrailWalkSession) {
        let currentHikeID = recorder.currentHike?.id
        if hike.belongsToActiveRecording(currentHikeID: currentHikeID) {
            self = hike.id == currentHikeID ? .recording(recorder) : .recordingElsewhere
        } else if walk.walkedHikeID == hike.id {
            self = .walk(walk)
        } else {
            return nil
        }
    }

    /// Called by the row's body and nowhere else, so a phase change re-runs the
    /// row.
    func status(of hike: Hike) -> TrailListBadge {
        switch self {
        case .recording(let recorder): Self.status(of: recorder.phase)
        case .recordingElsewhere: TrailListBadge(title: String(localized: "Recording"), tint: .red)
        case .walk(let walk):
            switch walk.phase {
            case .paused: TrailListBadge(title: String(localized: "Paused"), tint: .secondary)
            case .following, nil: TrailListBadge(title: String(localized: "Active"), tint: hike.tintOpaque)
            }
        }
    }

    private static func status(of phase: HikeRecorder.Phase) -> TrailListBadge {
        switch phase {
        case .idle: TrailListBadge(title: String(localized: "Recording"), tint: .red)
        case .recovering: TrailListBadge(title: String(localized: "Recovering"), tint: .orange)
        case .waitingForFix: TrailListBadge(title: String(localized: "Finding GPS"), tint: .orange)
        case .recording: TrailListBadge(title: String(localized: "Recording"), tint: .red)
        case .paused: TrailListBadge(title: String(localized: "Paused"), tint: .secondary)
        case .saving: TrailListBadge(title: String(localized: "Saving"), tint: .orange)
        case .unreadableJournal, .failed: TrailListBadge(title: String(localized: "Needs Attention"), tint: .red)
        }
    }
}
