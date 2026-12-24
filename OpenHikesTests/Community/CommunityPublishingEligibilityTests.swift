//
//  CommunityPublishingEligibilityTests.swift
//  OpenHikesTests
//
//  The gate in front of publishing, by both halves of its answer: the
//  ``Reason`` a hiker reads, and the ``CommunityPhotoTarget`` their photographs
//  are aimed at. Nothing downstream would catch a target with the wrong
//  listing: the photographs would be published onto somebody else's trail.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Community publishing eligibility")
struct CommunityPublishingEligibilityTests {
    private static func of(
        listingID: String? = nil,
        author: String? = nil,
        meters: Double = 5000,
        title: String = "Ostwand Scramble"
    ) -> CommunityPublishingEligibility {
        .of(
            importedFromListingID: listingID,
            importedAuthorName: author,
            distanceMeters: meters,
            title: title
        )
    }

    @Test("an ordinary recorded walk may be published")
    func ordinaryWalk() {
        #expect(Self.of() == .eligible)
        #expect(Self.of().isEligible)
        #expect(Self.of().reason == nil)
    }

    @Test("a hike saved from the community offers its photographs instead")
    func savedFromTheCommunity() {
        let eligibility = Self.of(listingID: "listing-1", author: "Anna")
        #expect(!eligibility.isEligible)
        #expect(eligibility.reason == .savedFromTheCommunity(author: "Anna"))
        #expect(eligibility.photoTarget?.listingID == "listing-1")
        #expect(eligibility.photoTarget?.authorName == "Anna")
        #expect(eligibility.photoTarget?.isCurated == false)
    }

    @Test("a trail saved from OpenStreetMap offers its photographs too")
    func savedFromOpenStreetMap() {
        let id = CommunityIdentity.curated(relationID: 12_345)
        let eligibility = Self.of(listingID: id, author: nil)
        #expect(eligibility.reason == .savedFromOpenStreetMap)
        #expect(eligibility.photoTarget?.listingID == id)
        #expect(eligibility.photoTarget?.isCurated == true)
        // Nobody published it, so there is nobody to name.
        #expect(eligibility.photoTarget?.authorName == nil)
    }

    @Test("an import with no credit is still an import")
    func savedWithoutACredit() {
        let eligibility = Self.of(listingID: "listing-1")
        #expect(eligibility.reason == .savedFromTheCommunity(author: nil))
        #expect(eligibility.photoTarget?.authorName == nil)
        let explanation = CommunityPublishingEligibility.Reason
            .savedFromTheCommunity(author: nil).explanation()
        #expect(explanation.contains("Another hiker"))
    }

    /// The form would say *Shared by* and no name.
    @Test("a blank credit is no credit")
    func blankCreditIsNoCredit() {
        #expect(Self.of(listingID: "listing-1", author: "   ").photoTarget?.authorName == nil)
    }

    @Test("the target is named by the hike it was saved as")
    func targetCarriesTheTitle() {
        let eligibility = Self.of(listingID: "listing-1", title: "Almbachklamm")
        #expect(eligibility.photoTarget?.title == "Almbachklamm")
    }

    /// Only a hike saved out of this app's community carries a listing's id. A
    /// route from another provider, walked and photographed by this hiker, is
    /// what the list is for.
    @Test("a hike imported from a file is not refused")
    func importedFromAFile() {
        #expect(Self.of(listingID: nil, author: nil) == .eligible)
    }

    @Test("a walk under the floor is refused and one on it is not")
    func theFloor() {
        let floor = CommunityPublishingEligibility.minimumDistanceMeters
        #expect(Self.of(meters: floor) == .eligible)
        #expect(Self.of(meters: floor - 1) == .refused(.tooShort(meters: floor - 1)))
        #expect(Self.of(meters: 0) == .refused(.tooShort(meters: 0)))
    }

    /// The floor asks whether a walk is worth listing, and photographs added to
    /// a trail list no walk.
    @Test("a short walk on a saved trail still offers its photographs")
    func provenanceOutranksLength() {
        let eligibility = Self.of(listingID: "listing-1", author: "Anna", meters: 10)
        #expect(eligibility.reason == .savedFromTheCommunity(author: "Anna"))
        #expect(eligibility.photoTarget?.listingID == "listing-1")
    }

    @Test("a short walk that retraces nothing offers nothing")
    func tooShortOffersNothing() {
        let eligibility = Self.of(meters: 10)
        #expect(eligibility == .refused(.tooShort(meters: 10)))
        #expect(eligibility.photoTarget == nil)
    }

    @Test("every reason says what to do instead", arguments: [
        CommunityPublishingEligibility.Reason.savedFromTheCommunity(author: "Anna"),
        .savedFromOpenStreetMap,
        .tooShort(meters: 300),
        .retreads(title: "Thumsee Ridge Traverse"),
    ])
    func refusalsAreActionable(reason: CommunityPublishingEligibility.Reason) {
        #expect(!reason.title.isEmpty)
        #expect(!reason.shortLabel.isEmpty)
        #expect(reason.explanation().count > reason.title.count)
    }

    @Test("a refusal names the hike and the author")
    func refusalsCarryTheirSpecifics() {
        #expect(
            CommunityPublishingEligibility.Reason
                .savedFromTheCommunity(author: "Anna").explanation().contains("Anna")
        )
        #expect(
            CommunityPublishingEligibility.Reason
                .retreads(title: "Thumsee Ridge Traverse")
                .explanation()
                .contains("Thumsee Ridge Traverse")
        )
    }

    /// Nothing regional is asked of `Locale.current`: CI's simulator is
    /// `en_US`, and other machines are metric. Each figure is pinned whole, so
    /// that a change to the unit or the rounding fails. Both figures, because a
    /// floor in another unit than the walk is a refusal nobody can check.
    @Test("the floor and the walk are quoted in the reader's own units", arguments: [
        ("de_DE", "1 km", "300 m"),
        ("ja_JP", "1 km", "300 m"),
        ("en_US", "0.62 mi", "1,000 ft"),
        ("en_GB", "0.62 mi", "350 yd"),
    ])
    func theFloorAndTheWalkAreRegional(identifier: String, floor: String, walked: String) {
        let explanation = CommunityPublishingEligibility.Reason
            .tooShort(meters: 300)
            .explanation(locale: Locale(identifier: identifier))
        #expect(explanation.contains(floor), "\(identifier) drew \"\(explanation)\"")
        #expect(explanation.contains(walked), "\(identifier) drew \"\(explanation)\"")
    }

    @Test("the floor and the walk are said to VoiceOver in words", arguments: [
        ("de_DE", "1 Kilometer", "300 Meter"),
        ("en_US", "0.62 miles", "1,000 feet"),
    ])
    func theFloorAndTheWalkAreSpokenInWords(identifier: String, floor: String, walked: String) {
        let explanation = CommunityPublishingEligibility.Reason
            .tooShort(meters: 300)
            .explanation(isSpoken: true, locale: Locale(identifier: identifier))
        #expect(explanation.contains(floor), "\(identifier) said \"\(explanation)\"")
        #expect(explanation.contains(walked), "\(identifier) said \"\(explanation)\"")
    }

    /// *Publish* checks the hike once more, so the refusal can arrive as a failure.
    @Test("a refusal of an upload is said to VoiceOver in words too")
    func aRefusedUploadIsSpokenInWords() {
        let reason = CommunityPublishingEligibility.Reason.tooShort(meters: 300)
        #expect(CommunityFailure.notEligible(reason).spokenSuggestion == reason.explanation(isSpoken: true))
        #expect(CommunityFailure.unreachable.spokenSuggestion == CommunityFailure.unreachable.recoverySuggestion)
    }

    /// A saved trail always has a listing for the photographs. A hike that was
    /// retraced may still be waiting for review, so that sentence must not
    /// promise them.
    @Test("only the two that always offer say the photographs can go")
    func onlyTheCertainOnesPromise() {
        let saved = CommunityPublishingEligibility.Reason
            .savedFromTheCommunity(author: "Anna").explanation()
        let curated = CommunityPublishingEligibility.Reason
            .savedFromOpenStreetMap.explanation()
        let retread = CommunityPublishingEligibility.Reason
            .retreads(title: "Thumsee Ridge Traverse").explanation()
        #expect(saved.contains("photographs") || saved.contains("photos"))
        #expect(curated.contains("photograph") || curated.contains("photo"))
        #expect(!retread.contains("photograph") && !retread.contains("photo"))
    }

    /// A retread is of the hiker's own hike, and naming them back to themselves
    /// would read as a stranger.
    @Test("only a community import names somebody to credit")
    func onlyACommunityImportHasAnAuthor() {
        #expect(
            CommunityPublishingEligibility.Reason
                .savedFromTheCommunity(author: "Anna").creditedAuthor == "Anna"
        )
        #expect(CommunityPublishingEligibility.Reason.savedFromOpenStreetMap.creditedAuthor == nil)
        #expect(
            CommunityPublishingEligibility.Reason
                .retreads(title: "Anything").creditedAuthor == nil
        )
        #expect(CommunityPublishingEligibility.Reason.tooShort(meters: 1).creditedAuthor == nil)
    }
}
