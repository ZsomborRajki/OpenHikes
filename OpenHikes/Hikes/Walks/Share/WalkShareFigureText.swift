//
//  WalkShareFigureText.swift
//  OpenHikes
//
//  A figure on the share card split into its numbers and its units, so the
//  card can draw "11" large and "km" small beside it.
//
//  The figures arrive as the app formats them everywhere else ("11 km",
//  "3h 50m", "2.8 km/h", "62%"), already in the reader's units and language,
//  and nothing here formats again: it only says which characters of that
//  text are the number. A unit drawn at the number's size was the widest
//  thing in the box, and four figures could not stand in one row.
//

import Foundation

nonisolated enum WalkShareFigureText {
    /// A stretch of a figure's text that is all number or all unit.
    struct Run: Equatable, Sendable {
        let text: String
        let isNumber: Bool
    }

    /// What may stand between two digits and still be part of the number: a
    /// decimal or grouping mark, or the colon of a clock.
    private static let joiners: Set<Character> = [".", ",", ":", "’", "'", "٫", "٬"]

    /// `value` as runs, in order, which joined give `value` back.
    ///
    /// A digit is number. So is a mark or a space with a digit on each side,
    /// which keeps "2.8", "1,234" and "1 234" whole, and leaves the space of
    /// "11 km" and of "3h 50m" with the unit.
    static func runs(of value: String) -> [Run] {
        let characters = Array(value)
        var runs: [Run] = []
        for (index, character) in characters.enumerated() {
            let isNumber = character.isNumber || (
                (joiners.contains(character) || character.isWhitespace)
                    && index > 0 && index < characters.count - 1
                    && characters[index - 1].isNumber && characters[index + 1].isNumber
            )
            if let last = runs.last, last.isNumber == isNumber {
                runs[runs.count - 1] = Run(text: last.text + String(character), isNumber: isNumber)
            } else {
                runs.append(Run(text: String(character), isNumber: isNumber))
            }
        }
        return runs
    }
}
