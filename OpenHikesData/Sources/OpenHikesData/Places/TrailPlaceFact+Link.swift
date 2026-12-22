//
//  TrailPlaceFact+Link.swift
//  OpenHikesData
//
//  Where a place's phone number and website lead. The tags are free text
//  written by strangers, and one tag can hold a list, separated by
//  semicolons. A value that gives no safe link gives none, and the card shows
//  it as text: that costs a tap, and a wrong number costs a call.
//

import Algorithms
import Foundation

nonisolated public extension TrailPlaceFact {
    /// The first number of a phone tag, as `tel:` and nothing but ASCII digits
    /// and a leading plus, or the first `http` or `https` page of a website
    /// tag. `nil` for every other kind.
    var link: URL? {
        switch kind {
        case .phone:
            value.split(separator: ";")
                .firstNonNil(DialableNumber.init(readFrom:))
                .flatMap { URL(string: "tel:\($0.dialed)") }
        case .website:
            // A semicolon that no address follows can be part of the address.
            value.split(separator: #/;\s*(?=https?:|www\.)/#.ignoresCase())
                .firstNonNil(Self.page(at:))
        default:
            nil
        }
    }

    private static func page(at address: Substring) -> URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              // A semicolon here is a list whose second item has no scheme.
              let host = url.host(), !host.isEmpty, !host.contains(";")
        else { return nil }
        return url
    }
}

/// One telephone number, read out of free text.
nonisolated private struct DialableNumber {
    /// E.164's longest number. More digits are two numbers run together.
    private static let maximumDigits = 15
    /// `112` is a number a tag can hold.
    private static let minimumDigits = 3
    /// The fewest for a number with its country code, or one with something
    /// written after it: `+49` or `1-800-HIKING` is cut short, not a number.
    private static let minimumDigitsWhenDoubtful = 7
    private static let countryCodeLengths = 1...3

    /// The countries whose own numbers begin with a zero that is dialed from
    /// abroad too: Italy, San Marino, Benin, Ivory Coast and Congo.
    private static let countryCodesKeepingZero: Set<String> = ["39", "378", "229", "225", "242"]

    let dialed: String

    /// `nil` when `text` holds no number that can be told from the rest of it.
    init?(readFrom text: Substring) {
        // A plus right after a digit starts nothing: `4350+12` is an extension.
        let plus = text.indices.first { index in
            text[index].isPlus
                && (index == text.startIndex || text[text.index(before: index)].decimalDigit == nil)
        }
        guard let start = plus ?? text.indices.first(where: { text[$0].decimalDigit != nil }) else { return nil }

        let written = plus == nil ? text[start...] : text[start...].dropFirst()
        let run = written.prefix { $0.decimalDigit != nil || $0.isPhonePunctuation }
        let digits = Self.digits(in: run, isInternational: plus != nil)

        let isDoubtful = plus != nil || run.endIndex != written.endIndex
        let fewest = isDoubtful ? Self.minimumDigitsWhenDoubtful : Self.minimumDigits
        guard (fewest...Self.maximumDigits).contains(digits.count) else { return nil }
        dialed = (plus == nil ? "" : "+") + digits
    }

    /// The digits of `run` in ASCII, without the `(0)` that some numbers carry
    /// after the country code for callers inside the country.
    private static func digits(in run: Substring, isInternational: Bool) -> String {
        var digits = ""
        var rest = run
        while let character = rest.first {
            if let bracketed = rest.prefixMatch(of: #/[(\[（]\s*0\s*[)\]）]/#),
               dropsZero(after: digits, isInternational: isInternational) {
                rest = rest[bracketed.range.upperBound...]
                continue
            }
            if let digit = character.decimalDigit {
                digits.append(String(digit))
            }
            rest = rest.dropFirst()
        }
        return digits
    }

    private static func dropsZero(after digits: String, isInternational: Bool) -> Bool {
        let internationalPrefix = "00"
        guard isInternational || digits.hasPrefix(internationalPrefix) else { return false }
        let countryCode = isInternational ? digits : String(digits.dropFirst(internationalPrefix.count))
        return countryCodeLengths.contains(countryCode.count) && !countryCodesKeepingZero.contains(countryCode)
    }
}

nonisolated private extension Character {
    /// The value of a decimal digit of any script, because `٠` is the zero
    /// key. `nil` for the rest of what `isNumber` accepts, such as `²` and `½`.
    var decimalDigit: Int? {
        guard unicodeScalars.count == 1,
              unicodeScalars.first?.properties.numericType == .decimal
        else { return nil }
        return wholeNumberValue
    }

    var isPlus: Bool {
        self == "+" || self == "＋"
    }

    /// What is written between the digits of one number.
    var isPhonePunctuation: Bool {
        if "./·'’−".contains(self) { return true }
        return unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .closePunctuation, .dashPunctuation, .format, .openPunctuation, .spaceSeparator: true
            default: false
            }
        }
    }
}
