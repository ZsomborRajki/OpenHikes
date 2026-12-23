//
//  TrailWidgetCanvas.swift
//  OpenWidget
//
//  The surface a trail and a recording are both drawn on.
//
//  **The map is a container background**, so that it runs edge to edge and the
//  system rounds it to the widget's corners. The system can also drop it, in
//  StandBy and on a tinted Home Screen, so the text has to stand on its own.
//
//  **A plain fill is under it**, for a snapshot whose map has not rendered.
//
//  **One accessibility element**, because a widget is one tap target. It is the
//  only place the trail's name is said.
//

import SwiftUI
import WidgetKit

extension View {
    /// Puts this text on the widget's canvas and reads the result as one thing.
    ///
    /// - Parameters:
    ///   - padding: How far in the text stands, inside the system's own content
    ///     margins.
    ///   - bottomPadding: The same for the bottom edge, where a trail's bottom
    ///     line stands on the ribbon drawn in `background`.
    ///   - label: Spoken first: the trail's name, or the recording's state.
    ///   - value: Spoken after it.
    ///   - background: What goes on the plain fill.
    func trailWidgetCanvas(
        padding: CGFloat,
        bottomPadding: CGFloat,
        label: String,
        value: WidgetSpokenValue,
        @ViewBuilder background: () -> some View
    ) -> some View {
        self
            .padding([.top, .horizontal], padding)
            .padding(.bottom, bottomPadding)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value.text)
            .containerBackground(for: .widget) {
                ZStack {
                    Rectangle().fill(.fill.tertiary)
                    background()
                }
            }
    }
}
