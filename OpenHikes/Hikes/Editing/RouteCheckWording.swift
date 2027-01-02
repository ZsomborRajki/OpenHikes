//
//  RouteCheckWording.swift
//  OpenHikes
//
//  What a section to check and its answers are called, on *Edit Route*
//  (``RouteChecksCard``) and on the hike's own screen
//  (``HikeRouteCheckNotice``).
//

import Foundation
import OpenHikesData

nonisolated enum RouteCheckWording {
    static func identifier(for choice: RouteCheck.Choice) -> String {
        switch choice {
        case .matched: "review-choice-trail"
        case .gps: "review-choice-gps"
        case .alternative(let id): "review-choice-alternative-\(id)"
        }
    }

    /// What happened on the stretch.
    ///
    /// - Parameter isSpoken: whether a time has its units in words, for
    ///   VoiceOver.
    static func prompt(for check: RouteCheck, isSpoken: Bool = false) -> String {
        switch check.kind {
        case .snapped:
            return String(localized: "The highlighted section was moved onto a mapped trail.")
        case .ambiguous:
            return gapLead(for: check, isSpoken: isSpoken)
                + String(localized: "The highlighted section has more than one plausible route.")
        case .gap:
            return gapLead(for: check, isSpoken: isSpoken) + (
                check.isBridged
                    ? String(localized: "The highlighted line follows a mapped trail across the gap.")
                    : String(localized: "No mapped route fits the gap, so the line is drawn straight across it.")
            )
        }
    }

    private static func gapLead(for check: RouteCheck, isSpoken: Bool) -> String {
        guard let seconds = check.unobservedSeconds else { return "" }
        let time = isSpoken ? HikeFormat.spokenDuration(seconds) : HikeFormat.duration(seconds)
        return String(localized: "No position was recorded for \(time). ")
    }

    static func title(for choice: RouteCheck.Choice, in check: RouteCheck) -> String {
        switch choice {
        case .matched:
            if let name = check.trailName { return String(localized: "Use \(name)") }
            return String(localized: "Use the mapped trail")
        case .gps:
            if check.kind == .gap { return String(localized: "Draw a straight line") }
            return String(localized: "Use GPS only")
        case .alternative(let id):
            return String(localized: "Option \(optionLabel(id))")
        }
    }

    /// What tells the answer apart from the others: what it follows, and
    /// how long the stretch is under it.
    ///
    /// - Parameter isSpoken: whether the length has its unit in words, for
    ///   VoiceOver.
    static func subtitle(
        for choice: RouteCheck.Choice,
        in check: RouteCheck,
        meters: Double,
        isSpoken: Bool = false
    ) -> String {
        let distance = isSpoken ? HikeFormat.spokenLength(meters) : HikeFormat.length(meters)
        switch choice {
        case .matched:
            return String(localized: "Snapped to the trail · \(distance)")
        case .gps:
            return check.kind == .gap
                ? String(localized: "Straight across the gap · \(distance)")
                : String(localized: "Keep the recorded line · \(distance)")
        case .alternative(let id):
            let names = check.alternatives.first { $0.id == id }?.trailNames ?? []
            let trail = names.isEmpty ? String(localized: "Unnamed trail") : names.joined(separator: ", ")
            return [trail, distance].joined(separator: isSpoken ? ", " : " · ")
        }
    }

    private static let alphabetCount = 26
    private static let uppercaseAScalar = 65

    /// Options are lettered.
    static func optionLabel(_ index: Int) -> String {
        guard index >= 0, index < alphabetCount,
              let scalar = UnicodeScalar(uppercaseAScalar + index) else { return "\(index + 1)" }
        return String(Character(scalar))
    }

    /// A line of what the hike's own screen says there is to look at.
    struct NoticeLine: Hashable {
        let text: String
        /// ``text`` as VoiceOver is given it, with its unit in words.
        let spokenText: String
    }

    static func noticeLines(for edit: RouteEdit) -> [NoticeLine] {
        var lines: [NoticeLine] = []
        let count = edit.uncheckedCount
        if count > 0 {
            let sections = String(localized: "\(count) sections to check")
            lines.append(NoticeLine(text: sections, spokenText: sections))
        }
        if let ends = edit.uncheckedNotOnFoot {
            lines.append(NoticeLine(
                text: notOnFoot(HikeFormat.length(ends.totalMeters)),
                spokenText: notOnFoot(HikeFormat.spokenLength(ends.totalMeters))
            ))
        }
        return lines
    }

    private static func notOnFoot(_ length: String) -> String {
        String(localized: "\(length) not on foot")
    }
}
