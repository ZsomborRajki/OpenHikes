//
//  WeatherFocusModifier.swift
//  OpenHikes
//
//  Points the weather badge at the selected trail and at the hiker who
//  records. The search and the map's location button set the subject
//  themselves, where they move the map.
//
//  `isRecording` and `hiker` are closures because the body that applies this
//  must read neither (*Render isolation, in practice* in `AGENTS.md`). The
//  first reads the recorder's phase, which moves at every pause, and is called
//  by this modifier's own body. The second changes with every fix, and is
//  called only by the change handler. `trail` is a value: what it moves with
//  re-runs that body anyway.
//
//  What a search may do while a recording runs is ``WeatherFocus``'s to
//  decide, and never a call site's.
//

import CoreLocation
import SwiftUI

extension View {
    /// Keeps `focus` pointed at what the app is showing.
    ///
    /// - Parameters:
    ///   - trail: the subject the current selection implies, or `nil` when
    ///     nothing is selected.
    ///   - isRecording: whether a recording owns the badge right now.
    ///   - hiker: where the hiker is, asked only as a recording starts.
    func weatherFocus(
        _ focus: WeatherFocus,
        trail: WeatherSubject?,
        isRecording: @escaping () -> Bool,
        hiker: @escaping () -> CLLocationCoordinate2D?
    ) -> some View {
        modifier(
            WeatherFocusModifier(
                focus: focus,
                trail: trail,
                isRecording: isRecording,
                hiker: hiker
            )
        )
    }
}

private struct WeatherFocusModifier: ViewModifier {
    let focus: WeatherFocus
    let trail: WeatherSubject?
    let isRecording: () -> Bool
    let hiker: () -> CLLocationCoordinate2D?

    func body(content: Content) -> some View {
        content
            .onChange(of: trail) { _, trail in
                // A deselection leaves the badge as it was.
                guard let trail else { return }
                focus.focus(on: trail)
            }
            // On whether a recording runs and not on its phase, so that a
            // pause does not hand the badge back to an earlier search.
            .onChange(of: isRecording(), initial: true) { _, isRecording in
                guard isRecording else {
                    focus.unpinFromHiker()
                    return
                }
                focus.pinToHiker(at: hiker())
            }
    }
}
