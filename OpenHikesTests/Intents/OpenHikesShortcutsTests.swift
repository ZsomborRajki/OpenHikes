//
//  OpenHikesShortcutsTests.swift
//  OpenHikesTests
//
//  The one thing about the shortcuts list that can be checked from here,
//  because an `AppShortcutPhrase` does not give its text back.
//  `StringCatalogTests` reads the phrases out of the source, and
//  `OpenHikesShortcuts.swift` says what the build checks.
//

import AppIntents
@testable import OpenHikes
import Testing

@Suite("OpenHikes shortcuts")
struct OpenHikesShortcutsTests {
    /// The system's ceiling on shortcuts offered per app.
    private static let systemCeiling = 10

    @Test("the offered shortcuts stay inside the system's ceiling")
    func shortcutsFitTheSystemCeiling() {
        #expect(OpenHikesShortcuts.appShortcuts.count <= Self.systemCeiling)
    }

    @Test("the app offers ten shortcuts")
    func allActionsAreOffered() {
        #expect(OpenHikesShortcuts.appShortcuts.count == 10)
    }
}
