//
//  HikeRenameTests.swift
//  OpenHikesTests
//
//  Tests for the hike rename feature: setting a custom name, falling back to
//  the original title when the custom name is cleared or blank, and round-
//  tripping the value through SwiftData.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Hike rename")
struct HikeRenameTests {

    // MARK: displayTitle logic

    @Test("displayTitle returns title when customName is nil")
    func displayTitleFallsBackToTitle() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        #expect(hike.customName == nil)
        #expect(hike.displayTitle == "Ridge Loop")
    }

    @Test("displayTitle returns customName when set")
    func displayTitleReturnsCustomName() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        hike.customName = "My Favourite Hike"
        #expect(hike.displayTitle == "My Favourite Hike")
    }

    @Test("displayTitle falls back to title when customName is empty string")
    func displayTitleIgnoresEmptyCustomName() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        hike.customName = ""
        #expect(hike.displayTitle == "Ridge Loop")
    }

    /// The name this test used to carry ("falls back to title when customName
    /// is whitespace only") described the opposite of what it asserts, and of
    /// what ``Hike/displayTitle`` does. The behaviour is deliberate — the
    /// getter tests `isEmpty`, not blankness, and trimming belongs to the UI
    /// layer, which `commitWhitespaceDraftClearsCustomName` below covers — so
    /// the name moved rather than the assertion.
    @Test("displayTitle uses a whitespace-only customName as written")
    func displayTitleKeepsBlankCustomName() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        hike.customName = "   "
        #expect(hike.displayTitle == "   ")
    }

    @Test("clearing customName restores original title")
    func clearingCustomNameRestoresTitle() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        hike.customName = "Renamed"
        #expect(hike.displayTitle == "Renamed")
        hike.customName = nil
        #expect(hike.displayTitle == "Ridge Loop")
    }

    // MARK: Commit logic

    /// *Rename* and Return, with `draft` typed over something else in between,
    /// or nothing typed.
    ///
    /// - Parameter elsewhere: What another device does to the hike meanwhile.
    private func applyRename(to hike: Hike, draft: String?, elsewhere: (Hike) -> Void = { _ in /* nothing */ }) {
        let interaction = HikeDetailInteraction()
        interaction.startRenaming(hike)
        #expect(interaction.isEditingTitle && interaction.titleDraft == hike.displayTitle)
        if let draft {
            interaction.titleDraft = "Typed first"
            interaction.titleDraft = draft
        }
        elsewhere(hike)
        interaction.finishRenaming(hike)
        #expect(!interaction.isEditingTitle)
    }

    @Test("committing a non-empty draft sets customName")
    func commitNonEmptyDraftSetsCustomName() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        applyRename(to: hike, draft: "Custom Name")
        #expect(hike.customName == "Custom Name")
        #expect(hike.displayTitle == "Custom Name")
    }

    @Test("committing an empty draft clears customName")
    func commitEmptyDraftClearsCustomName() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        hike.customName = "Old Custom Name"
        applyRename(to: hike, draft: "")
        #expect(hike.customName == nil)
        #expect(hike.displayTitle == "Ridge Loop")
    }

    @Test("committing a whitespace-only draft clears customName")
    func commitWhitespaceDraftClearsCustomName() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        hike.customName = "Old"
        applyRename(to: hike, draft: "   \t\n  ")
        #expect(hike.customName == nil)
        #expect(hike.displayTitle == "Ridge Loop")
    }

    @Test("committing a draft trims surrounding whitespace")
    func commitDraftTrimsWhitespace() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        applyRename(to: hike, draft: "  Sunrise Walk  ")
        #expect(hike.customName == "Sunrise Walk")
        #expect(hike.displayTitle == "Sunrise Walk")
    }

    @Test(
        "a field left alone, typed back or with a space at its end keeps a name from another device",
        arguments: [nil, "Ridge Loop", "Ridge Loop "]
    )
    func unchangedDraftKeepsANewerName(draft: String?) {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        applyRename(to: hike, draft: draft) { $0.customName = "Renamed elsewhere" }
        #expect(hike.displayTitle == "Renamed elsewhere")
    }

    @Test("a changed name wins over one from another device, an emptied one too")
    func changedDraftWins() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        hike.customName = "Old Custom Name"
        applyRename(to: hike, draft: "Ridge with Anna") { $0.customName = "Renamed elsewhere" }
        #expect(hike.customName == "Ridge with Anna")
        applyRename(to: hike, draft: "") { $0.customName = "Renamed elsewhere" }
        #expect(hike.customName == nil)
    }

    @Test("the hike's own title typed after another device put it back is no custom name")
    func ownTitleIsNoCustomName() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        hike.customName = "Old Custom Name"
        applyRename(to: hike, draft: "Ridge Loop") { $0.customName = nil }
        #expect(hike.customName == nil)
    }

    /// Any write to a mirrored column is a sync, one of the same value too.
    @Test("a rename that changes nothing writes nothing", arguments: ["Ridge Loop", ""])
    func unchangedDraftWritesNothing(draft: String) throws {
        let context = try Fixture.modelContext()
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        context.insert(hike)
        try context.save()

        applyRename(to: hike, draft: draft)

        #expect(hike.customName == nil, "the hike's own title is not a custom name")
        #expect(!context.hasChanges)
    }

    /// The rename field is one of the two places a person's own text becomes a
    /// title, and the bound has to hold here or it holds nowhere — see
    /// ``HikeTitle`` for why the cut is here rather than in the payload.
    @Test("committing an overlong draft stores the bounded name")
    func commitDraftIsBounded() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        let draft = String(repeating: "a", count: HikeTitle.maximumCharacters * 4)

        applyRename(to: hike, draft: draft)

        #expect(hike.customName?.count == HikeTitle.maximumCharacters)
        #expect(hike.displayTitle == hike.customName)
    }

    /// A name that already fits is stored as written. Without this, a bound
    /// that quietly cut every title by a character would look identical to a
    /// working one in the test above.
    @Test("a draft at the bound is stored untouched")
    func commitDraftAtTheBoundIsUnchanged() {
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000)
        let draft = String(repeating: "b", count: HikeTitle.maximumCharacters)

        applyRename(to: hike, draft: draft)

        #expect(hike.customName == draft)
    }

    // MARK: Persistence

    @Test("customName survives a SwiftData round-trip")
    func customNamePersists() throws {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let id = UUID()
        let hike = Hike(title: "Ridge Loop", distanceMeters: 1000, id: id)
        hike.customName = "Persisted Name"
        context.insert(hike)
        try context.save()

        let fetched = try Fixture.hike(id, in: context)
        #expect(fetched.customName == "Persisted Name")
        #expect(fetched.displayTitle == "Persisted Name")
    }

    @Test("nil customName is preserved on save")
    func nilCustomNamePersists() throws {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let id = UUID()
        context.insert(Hike(title: "No Rename", distanceMeters: 500, id: id))
        try context.save()

        let fetched = try Fixture.hike(id, in: context)
        #expect(fetched.customName == nil)
        #expect(fetched.displayTitle == "No Rename")
    }
}
