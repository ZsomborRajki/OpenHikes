//
//  AccessibilityAuditSupport.swift
//  OpenHikesUITests
//
//  The accessibility audit every sweep runs, and the argument for each issue it
//  ignores. Leaving out another audit needs an argument as good beside it.
//

import XCTest

nonisolated enum AccessibilityAudit {
    /// Three audits are left out, because what they report is not the app's.
    ///
    /// - `.contrast` reads rendered pixels, and every control on the sheet sits
    ///   on glass over a map, so the ratio it measures is that of whatever
    ///   tiles are underneath.
    /// - `.textClipped` measures MapKit's own attribution and scale views.
    /// - `.dynamicType` reports SwiftUI nodes whose font it cannot read, a
    ///   navigation bar's system buttons and a `Form`'s footers among them,
    ///   which the app neither styles nor sizes. The fonts the app sets are
    ///   semantic or a `@ScaledMetric` size, and scale. Its fixed sizes are
    ///   decorative glyphs in fixed frames, hidden from VoiceOver.
    static let types: XCUIAccessibilityAuditType = .all
        .subtracting(.contrast)
        .subtracting(.textClipped)
        .subtracting(.dynamicType)

    static let systemOwnedIdentifiers: Set<String> = [
        "trail-map",
    ]

    /// What it takes to find the view again. The type and the frame are there
    /// for an issue the audit attributes to no identifier, or to no element.
    @MainActor
    static func report(_ issue: XCUIAccessibilityAuditIssue) -> String {
        let element = issue.element
        let parts = [
            element?.identifier,
            element?.label,
            element?.value as? String,
        ].compactMap { part in
            (part?.isEmpty == false) ? part : nil
        }
        let subject = parts.isEmpty
            ? (element?.elementType).map { "element type \($0.rawValue)" }
                ?? "an unidentifiable element"
            : parts.joined(separator: " / ")
        let frame = element.map { "\n Frame: \($0.frame)" } ?? ""
        return """
            \(issue.compactDescription)
            \(issue.detailedDescription)
            Element: \(subject)\(frame)
            """
    }

    /// Whether an issue is about something the app does not build.
    ///
    /// MapKit draws its own compass, scale, attribution and annotation views
    /// inside ``MapView``. They carry no identifier, so the only handle on them
    /// is their class, which the detailed description names, or the map they
    /// are attributed to.
    ///
    /// Element detection with no element is the map's tiles. It reads rendered
    /// pixels, and a tile has names drawn into it: text with no element behind
    /// it, because it is a picture of text. Behind a presented sheet the map is
    /// not in the accessibility tree, so those issues arrive with no element at
    /// all. Nothing of the app's arrives like that: a `Text` the app forgot to
    /// expose is still attributed to the element that drew it, and still
    /// reported.
    @MainActor
    static func isSystemOwned(
        _ issue: XCUIAccessibilityAuditIssue
    ) -> Bool {
        if let identifier = issue.element?.identifier,
           Self.systemOwnedIdentifiers.contains(identifier) {
            return true
        }
        if issue.auditType == .elementDetection, issue.element == nil {
            return true
        }
        return issue.detailedDescription
            .split { !$0.isLetter && !$0.isNumber }
            .contains { $0.hasPrefix("MK") }
    }
}

extension XCTestCase {
    /// Runs the audit and reports every issue at once, not the first alone.
    @MainActor
    func audit(
        _ app: XCUIApplication,
        for types: XCUIAccessibilityAuditType = AccessibilityAudit.types,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        var reports: [String] = []
        try app.performAccessibilityAudit(for: types) { issue in
            if !AccessibilityAudit.isSystemOwned(issue) {
                reports.append(AccessibilityAudit.report(issue))
            }
            // Always handled: a reported issue has been collected above.
            return true
        }
        guard reports.isEmpty else {
            XCTFail(
                "\(reports.count) accessibility issue(s):\n"
                    + reports.joined(separator: "\n\n"),
                file: file,
                line: line
            )
            return
        }
    }
}

/// The pages Settings' menu pushes, each by its row's identifier and the title
/// in the bar over it. The row of the blocks' page is drawn only once somebody
/// is blocked.
nonisolated enum SettingsPage: String, CaseIterable {
    case about = "settings-about"
    case appIcon = "settings-app-icon"
    case blocked = "settings-blocked"
    case healthAndPhotos = "settings-health-photos"
    case hiking = "settings-hiking"
    case iCloud = "settings-icloud"
    case lockScreen = "settings-lock-screen"
    case storage = "settings-storage"

    var title: String {
        switch self {
        case .about: "About"
        case .appIcon: "App Icon"
        case .blocked: "Blocked"
        case .healthAndPhotos: "Health & Photos"
        case .hiking: "Hiking"
        case .iCloud: "iCloud"
        case .lockScreen: "Lock Screen & Widget"
        case .storage: "Storage"
        }
    }

    /// The pages every launch lists.
    static let alwaysListed: [Self] = allCases.filter { $0 != .blocked }
}
