//
//  TrailWidgetCanvas.swift
//  OpenWidget
//
//  The surface both widget states are drawn on.
//
//  A trail and a recording in progress share a shape: text over a map that is
//  the widget's *background* rather than a subview, on a plain fill that shows
//  through until the first render lands, read as one element because the whole
//  widget is one tap target.
//
//  Each half of that has a reason, and each was written out twice.
//
//  **The map is a container background**, so it runs edge to edge under the
//  text and the system rounds it to the widget's own corner radius. It also
//  means the system can drop it wherever container backgrounds do not belong —
//  StandBy, a tinted Home Screen — and the text still stands on its own.
//
//  **The plain fill is underneath it**, because a snapshot that has not
//  rendered yet, or never will, leaves the fallback glyph needing something
//  behind it.
//
//  **One accessibility element**, because a widget is one tap target: the
//  trail's name is spoken on every family even though none of them draw it any
//  more, and for a recording it is the only place the paused state is put into
//  words.
//

import SwiftUI
import WidgetKit

extension View {
    /// Puts this text on the widget's canvas and reads the result as one
    /// thing.
    ///
    /// - Parameters:
    ///   - padding: How far in the text stands, inside the system's own
    ///     content margins.
    ///   - bottomPadding: The same for the bottom edge, which is a trail's
    ///     to say: its bottom line stands on the ribbon drawn in
    ///     `background`.
    ///   - label: Spoken first. The trail's name in both states.
    ///   - value: Spoken after it — the status line and the stat chips, which
    ///     is where the two states genuinely differ, and a recording's clock,
    ///     which goes on counting.
    ///   - background: What goes on the plain fill. The map, and for a trail
    ///     with a rendered basemap the scrim over it.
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
