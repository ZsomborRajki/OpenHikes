//
//  WidgetSpokenValue.swift
//  OpenWidget
//
//  What a widget's one accessibility element says after its name: words,
//  and among them a recording's clock, which goes on counting.
//
//  **The spoken clock is the drawn clock.** A recording's widget draws
//  `Text(timerInterval:)`, which the system ticks between two redraws, and a
//  redraw can be twenty minutes away, or six hours while the recording is
//  paused. Spoken as the words it stood at when the payload was written, the
//  clock told VoiceOver one minute while the widget showed an hour and one.
//  So the same timer is put into the element's value, where the system keeps
//  it as it keeps the one on screen: read off a Home Screen widget twice,
//  66 seconds apart, the value went from 10:41 to 11:47 with no redraw
//  between.
//
//  The widget is still one element, and the drawn timer is still hidden from
//  VoiceOver: a second element with nothing but a running number in it would
//  say what this one says, without the word that says what it counts.
//
//  The parts are kept, and not only the sentence, so that a suite reads the
//  words without rendering a widget.
//

import Foundation
import SwiftUI

nonisolated struct WidgetSpokenValue: Equatable {
    enum Part: Equatable {
        case words(String)
        /// A recording's clock: what it counts, and where it counts up
        /// from. `written` is what it read when the payload was written.
        case clock(label: String, start: Date, written: String)

        var words: String {
            switch self {
            case let .words(words): words
            case let .clock(label, _, written): "\(label) \(written)"
            }
        }

        var isEmpty: Bool {
            if case let .words(words) = self { return words.isEmpty }
            return false
        }
    }

    /// A clock, and what is said either side of it.
    struct Live: Equatable {
        /// Everything up to the clock, the word for what it counts
        /// included.
        let lead: String
        let start: Date
        let rest: String
    }

    /// Far enough ahead that no recording reaches it, as for the clock that
    /// is drawn.
    private static let openEnded: TimeInterval = 60 * 60 * 24 * 7
    private static let separator = ", "

    /// The parts that say something, in the order they are said.
    let parts: [Part]

    /// Anything missing or empty is left out rather than announced.
    init(_ parts: [Part?]) {
        self.parts = parts.compactMap(\.self).filter { !$0.isEmpty }
    }

    /// Everything as words, a clock among them as it stood when it was
    /// written.
    var words: String {
        parts.map(\.words).joined(separator: Self.separator)
    }

    /// The first clock among the parts, with the words before it and after
    /// it. A widget draws one clock, and a second would be said as written.
    var live: Live? {
        for (index, part) in zip(parts.indices, parts) {
            guard case let .clock(label, start, _) = part else { continue }
            let before = Self(Array(parts[..<index])).words
            let after = Self(Array(parts[(index + 1)...])).words
            return Live(
                lead: (before.isEmpty ? "" : before + Self.separator) + label + " ",
                start: start,
                rest: after.isEmpty ? "" : Self.separator + after
            )
        }
        return nil
    }

    /// What the element is given: the words, with the clock counting.
    var text: Text {
        guard let live else { return Text(verbatim: words) }
        let clock = Text(
            timerInterval: live.start...live.start.addingTimeInterval(Self.openEnded),
            countsDown: false
        )
        return Text("\(live.lead)\(clock)\(live.rest)")
    }
}
