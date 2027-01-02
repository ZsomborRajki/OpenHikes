//
//  WidgetSpokenValue.swift
//  OpenWidget
//
//  What the one accessibility element of a widget or a Live Activity says after
//  its name: words, and among them a walk's clock, which goes on counting.
//
//  **The spoken clock is the drawn clock**, a `Text(timerInterval:)` in the
//  element's value, which the system ticks as it does the one on screen: read
//  twice, 66 seconds apart, it went from 10:41 to 11:47 with no redraw between.
//  Written as words it would stand still until the next redraw, which can be
//  twenty minutes away, or six hours while the recording is paused.
//
//  The widget is still one element: a second one holding only a running number
//  would not say what it counts.
//

import Foundation
import SwiftUI

nonisolated struct WidgetSpokenValue: Equatable {
    enum Part: Equatable {
        case words(String)
        /// A walk's clock: what it counts, and where it counts up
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

    private static let separator = ", "

    /// The parts that say something, in the order they are said.
    let parts: [Part]

    /// Anything missing or empty is left out.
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
        return Text("\(live.lead)\(Text(countingUpFrom: live.start))\(live.rest)")
    }
}
