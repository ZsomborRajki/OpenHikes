//
//  WatchJunctionCue.swift
//  OpenHikesWatch
//
//  A junction warning on the wrist: a tap, and which way, for a few seconds.
//  ``JunctionAnnouncer`` decides it, as it does on the phone, against the
//  junctions sent with the trail, so a hiker with both hears and feels one fork
//  at one distance.
//
//  The tap is played here and not by a view's `sensoryFeedback`, because it
//  matters most with the wrist down, when nothing is drawing. It is
//  `.notification` for every maneuver: WatchKit's haptics for left and right
//  are only for an app running a navigation session.
//

import Accessibility
import Foundation
import Observation
import OpenHikesShared
import WatchKit

@MainActor
@Observable
final class WatchJunctionCue {
    struct Shown: Equatable {
        /// Which cue this is, so a dismissal timed for one never takes down
        /// the next.
        let id: Int
        let maneuver: JunctionManeuver
        /// How far ahead, as a figure, or `nil` for the cue at the junction.
        let distance: String?
    }

    private(set) var shown: Shown?
    @ObservationIgnored private var shownCount = 0

    func show(_ cue: JunctionCue) {
        shownCount += 1
        shown = Shown(id: shownCount, maneuver: cue.maneuver, distance: cue.shortDistance())
        WKInterfaceDevice.current().play(.notification)
        // Here and not in the banner, which is on screen twice while a sheet
        // is up. High, because the wrist raised for the tap can make VoiceOver
        // read the screen, which would cut an ordinary announcement off.
        var words = AttributedString(cue.announcement)
        words.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(words).post()
    }

    /// Takes down cue `id`, if it is still the one shown.
    func dismiss(_ id: Int) {
        guard shown?.id == id else { return }
        shown = nil
    }

    func clear() {
        shown = nil
    }
}
