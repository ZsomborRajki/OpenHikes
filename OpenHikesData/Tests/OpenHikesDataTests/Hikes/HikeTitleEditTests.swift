//
//  HikeTitleEditTests.swift
//  OpenHikesDataTests
//
//  What a name typed into a field means for the hike behind it.
//  ``HikeTitleEdit`` argues its three answers.
//

import Foundation
@testable import OpenHikesData
import Testing

@Suite("Hike title edit")
struct HikeTitleEditTests {
    @Test("a new name renames the hike")
    func aNewNameRenames() {
        #expect(
            HikeTitleEdit.of("Thumsee Ridge", against: "Morning walk")
                == .renamed("Thumsee Ridge")
        )
    }

    /// Wrong, it costs a sync and shows nothing on screen.
    @Test("text nobody touched writes nothing")
    func untouchedTextWritesNothing() {
        #expect(HikeTitleEdit.of("Morning walk", against: "Morning walk") == .unchanged)
    }

    @Test("whitespace around an unchanged name is still unchanged")
    func paddedTextIsStillUnchanged() {
        #expect(HikeTitleEdit.of("  Morning walk  ", against: "Morning walk") == .unchanged)
    }

    @Test("a name past the bound is unchanged until it is typed in, and typing past the bound changes nothing")
    func theBoundIsNoChange() {
        let longest = String(repeating: "a", count: HikeTitle.maximumCharacters)
        #expect(HikeTitleEdit.of(longest + "a", against: longest + "a") == .unchanged)
        #expect(HikeTitleEdit.of(longest, against: longest + "a") == .renamed(longest))
        #expect(HikeTitleEdit.of(longest + "a", against: longest) == .unchanged)
    }

    @Test("an emptied field takes the custom name off")
    func emptyFieldClearsTheCustomName() {
        #expect(HikeTitleEdit.of("", against: "Morning walk") == .renamed(nil))
        #expect(HikeTitleEdit.of("   ", against: "Morning walk") == .renamed(nil))
    }

    /// There is no name to take off.
    @Test("emptying a hike that was never named writes nothing")
    func emptyFieldOnAnUnnamedHikeWritesNothing() {
        #expect(HikeTitleEdit.of("", against: "") == .unchanged)
    }

    @Test("a name entered here is bounded like every other")
    func longNamesAreBounded() {
        let overlong = String(repeating: "a", count: HikeTitle.maximumCharacters + 50)

        guard case .renamed(let name) = HikeTitleEdit.of(overlong, against: "Morning walk") else {
            Issue.record("an overlong name is still a rename")
            return
        }

        #expect(name?.count == HikeTitle.maximumCharacters)
    }

    /// A grapheme cluster has no length limit: the byte bound holds it.
    @Test("a name that is one enormous character is bounded too")
    func combiningMarksAreBounded() {
        let single = "a" + String(repeating: "\u{0301}", count: 5000)

        guard case .renamed(let name) = HikeTitleEdit.of(single, against: "Morning walk") else {
            Issue.record("an overlong name is still a rename")
            return
        }

        #expect((name?.utf8.count ?? 0) <= HikeTitle.maximumUTF8Bytes)
    }
}
