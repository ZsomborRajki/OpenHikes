//
//  HikeDeletionPromptTests.swift
//  OpenHikesTests
//
//  What the hiker is told before a hike goes, asserted without a screen.
//
//  `HikeDeletionPrompt` is a value type for the reason `CommunityReport` is:
//  the wording *is* the fix here. A dialog that appears but describes the
//  wrong thing is the same bug as no dialog at all — a hiker who reads "are
//  you sure?" and taps through has not been told that the photographs are
//  going and that they are going from every device.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Hike deletion prompt")
struct HikeDeletionPromptTests {
    private static func prompt(
        title: String = "Ben Nevis",
        photos: Int = 0,
        walks: Int = 0,
        hasSharedLink: Bool = false,
        publication: CommunityPublicationState = .notShared,
        contribution: CommunityContributionState = .notShared
    ) -> HikeDeletionPrompt {
        HikeDeletionPrompt(
            title: title,
            photoCount: photos,
            walkCount: walks,
            hasSharedLink: hasSharedLink,
            publication: publication,
            contribution: contribution,
            removalRequests: []
        )
    }

    /// A swipe on the wrong row is the mistake this exists to catch, and a
    /// generic title cannot catch it.
    @Test("the title names the hike")
    func namesTheHike() {
        #expect(Self.prompt(title: "Ben Nevis").title.contains("Ben Nevis"))
    }

    /// The route is always what goes, so it is always named.
    @Test("the route and the statistics are always named")
    func alwaysNamesTheRoute() {
        let message = Self.prompt().message
        #expect(message.contains("route"))
        #expect(message.contains("statistics"))
    }

    /// The half no care on this phone can undo. `Hike` is mirrored, so the
    /// deletion travels — and that is the sentence a hiker deleting a hike to
    /// tidy one device most needs before they tap.
    @Test("every prompt says the other devices lose it too", arguments: [
        (0, 0), (3, 0), (0, 2), (3, 2),
    ])
    func namesTheOtherDevices(photos: Int, walks: Int) {
        #expect(Self.prompt(photos: photos, walks: walks).message.contains("other devices"))
    }

    /// Named only when there are some: a hike with no photographs must not be
    /// described as though the hiker were about to lose photographs.
    @Test("photographs are named when there are any, and not when there are none")
    func photographs() {
        #expect(Self.prompt(photos: 0).message.contains("photograph") == false)
        #expect(Self.prompt(photos: 1).message.contains("1 photograph"))
        #expect(Self.prompt(photos: 3).message.contains("3 photographs"))
    }

    /// The recorded history cascades with the hike, and nothing on screen says so
    /// anywhere else.
    @Test("activities are named when there are any, and not when there are none")
    func walks() {
        #expect(Self.prompt(walks: 0).message.contains("activit") == false)
        #expect(Self.prompt(walks: 1).message.contains("1 activity"))
        #expect(Self.prompt(walks: 4).message.contains("4 activities"))
    }

    /// Both, in the order of what cannot come back.
    @Test("a hike with both names both, photographs first")
    func bothNamedPhotographsFirst() throws {
        let message = Self.prompt(photos: 2, walks: 3).message
        let photographs = try #require(message.range(of: "2 photographs"))
        let walks = try #require(message.range(of: "3 activities"))
        #expect(photographs.lowerBound < walks.lowerBound)
    }

    /// The promise the privacy policy and the terms both make is that removing
    /// a hike from your own device does not withdraw a submission. This is the
    /// one moment the app can say so — and it must not imply otherwise by
    /// staying quiet.
    @Test("a published hike is told its public copy stays up")
    func publishedCopyStaysUp() {
        let message = Self.prompt(publication: .published).message
        #expect(message.contains("published copy"))
        #expect(message.contains("does not take it down"))
    }

    /// A submission in flight is the same news in different words: sent is not
    /// published, and neither is withdrawn by a deletion.
    @Test("a hike awaiting review is told its submission stands")
    func submissionStands() {
        let message = Self.prompt(publication: .awaitingReview).message
        #expect(message.contains("does not withdraw it"))
    }

    /// An upload the app was closed over: only this device's own row names it,
    /// and the deletion takes that row too.
    @Test("a hike whose upload nobody has answered for is told its copy stands")
    func unansweredUploadStands() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        #expect(hike.communitySubmissionToWithdraw == nil)

        hike.unansweredUpload = UnansweredCommunityUpload(
            submissionID: "submission-7",
            photoIDs: [],
            lastSentAt: .now
        )

        let prompt = HikeDeletionPrompt(hike: hike)
        #expect(prompt.message.contains("does not withdraw it"))
        #expect(prompt.removalRequests.map(\.submissionID) == ["submission-7"])
    }

    /// The words cannot say that a trail shows them, because a set waiting for
    /// review reads the same.
    @Test(
        "photographs sent to a trail are told to stay, reviewed or not",
        arguments: [CommunityContributionState.awaitingReview, .published]
    )
    func sentPhotographsStay(contribution: CommunityContributionState) {
        #expect(
            Self.prompt(contribution: contribution).message == """
                Its route and statistics are deleted for good. \
                This also removes it from your other devices. \
                The photos you sent to the community stay where they are; \
                deleting this hike does not remove them.
                """
        )
    }

    /// One sentence for the two, which leaves the question about as long as it
    /// is for either.
    @Test(
        "a hike shared with photographs sent after it is told both stay",
        arguments: [CommunityPublicationState.awaitingReview, .published],
        [CommunityContributionState.awaitingReview, .published]
    )
    func copyAndPhotographsStay(
        publication: CommunityPublicationState,
        contribution: CommunityContributionState
    ) {
        #expect(
            Self.prompt(publication: publication, contribution: contribution).message == """
                Its route and statistics are deleted for good. \
                This also removes it from your other devices. \
                The copy and the photos you sent to the community stay where they are; \
                deleting this hike does not remove them.
                """
        )
    }

    /// What one of a hike's two uploads has come to.
    nonisolated enum Upload: CaseIterable {
        case published
        /// Sent from this device or another: these columns are mirrored.
        case waiting
        /// Only this device's own row names it, on its way or never answered for.
        case unanswered
        /// The review queue was never told, and only the marker survived.
        case unqueued

        @MainActor
        func write(_ kind: CommunityUploadKind, on hike: Hike) {
            switch self {
            case .published:
                hike[keyPath: kind.submission] = "sent"
                hike[keyPath: kind.result] = "published"
            case .waiting:
                hike[keyPath: kind.submission] = "sent"
            case .unanswered:
                hike[keyPath: kind.unanswered] = UnansweredCommunityUpload(
                    submissionID: "sent",
                    photoIDs: [],
                    lastSentAt: .now
                )
            case .unqueued:
                hike[keyPath: kind.marker] = "sent"
            }
        }
    }

    @Test("a hike that was shared is offered its own removal request", arguments: Upload.allCases)
    func offersRemovalFirst(upload: Upload) throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        upload.write(.route, on: hike)

        let prompt = HikeDeletionPrompt(hike: hike)
        let request = try #require(CommunityWithdrawal(hike: hike))

        #expect(prompt.removalRequests == [request])
        #expect(prompt.removalRequests.map(\.askFirstTitle) == ["Ask for Removal First"])
    }

    /// A hike saved from OpenStreetMap or from somebody else's listing, which
    /// was never shared itself.
    @Test("a hike that only sent photographs is offered the request about them", arguments: Upload.allCases)
    func offersPhotoRemovalFirst(upload: Upload) throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        upload.write(.photos, on: hike)

        let prompt = HikeDeletionPrompt(hike: hike)
        let request = try #require(CommunityWithdrawal(contributedPhotosOf: hike))

        #expect(prompt.message.contains("The photos you sent to the community stay where they are"))
        #expect(prompt.removalRequests == [request])
        #expect(prompt.removalRequests.map(\.askFirstTitle) == ["Ask for Photo Removal First"])
    }

    @Test("a hike that sent both is offered both requests, its own first")
    func offersBothRequests() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        hike.communityListingID = "listing-1"
        hike.communityPhotoSubmissionID = "photo-submission-9"

        let prompt = HikeDeletionPrompt(hike: hike)

        #expect(prompt.message.contains("The copy and the photos you sent to the community"))
        #expect(prompt.removalRequests.map(\.askFirstTitle) == [
            "Ask for Removal First",
            "Ask for Photo Removal First",
        ])
        #expect(prompt.removalRequests.map(\.submissionID) == ["submission-1", "photo-submission-9"])
    }

    /// And a hike that was never shared is told nothing about the community,
    /// because there is nothing to tell.
    @Test("an unshared hike says nothing about the community")
    func unsharedSaysNothing() throws {
        let context = try Fixture.modelContext()
        let prompt = HikeDeletionPrompt(hike: Fixture.hike(in: context))
        #expect(!prompt.message.lowercased().contains("community"))
        #expect(!prompt.message.lowercased().contains("published"))
        #expect(prompt.removalRequests.isEmpty)
    }

    /// A hiker told that a published copy stays up would expect a link to stay
    /// up too, and the deletion stops it.
    @Test("a hike with a link is told the link stops working, however many it has", arguments: [1, 2])
    func sharedLinkStops(links: Int) throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        for _ in 0..<links { Self.link(to: hike.id, isConfirmed: true, in: context) }
        #expect(
            HikeDeletionPrompt(hike: hike).message == """
                Its route and statistics are deleted for good. \
                This also removes it from your other devices. \
                Any shared link to it stops working.
                """
        )
    }

    /// Another hike's link, and a link whose save never landed and so was
    /// never handed out, are neither of them this hike's to lose.
    @Test("a hike nobody holds a link to is told nothing about one")
    func noLinkSaysNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let unlinked = """
            Its route and statistics are deleted for good. \
            This also removes it from your other devices.
            """
        #expect(HikeDeletionPrompt(hike: hike).message == unlinked)

        Self.link(to: UUID(), isConfirmed: true, in: context)
        Self.link(to: hike.id, isConfirmed: false, in: context)
        #expect(HikeDeletionPrompt(hike: hike).message == unlinked)
    }

    /// The link stops and the community's copy does not, so a hike shared
    /// both ways is told both.
    @Test("a hike shared by link and published is told what happens to each")
    func linkAndPublishedCopy() {
        let message = Self.prompt(hasSharedLink: true, publication: .published).message
        #expect(message.contains("link to it stops working"))
        #expect(message.contains("does not take it down"))
    }

    private static func link(to hikeID: UUID, isConfirmed: Bool, in context: ModelContext) {
        let link = HikeShareLink(linkID: HikeLink.makeID(), hikeID: hikeID, digest: "", createdAt: .now)
        link.isConfirmed = isConfirmed
        context.insert(link)
    }

    /// The button is named for the act rather than left as "Delete", so the
    /// dialog's two buttons cannot be told apart only by their role.
    @Test("the confirming button names what it deletes")
    func confirmTitle() {
        #expect(Self.prompt().confirmTitle == "Delete Hike")
    }
}
