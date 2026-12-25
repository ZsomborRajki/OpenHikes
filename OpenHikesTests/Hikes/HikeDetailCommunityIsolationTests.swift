//
//  HikeDetailCommunityIsolationTests.swift
//  OpenHikesTests
//
//  The community button on a hike's screen offers *Ask for Photo Removal* by
//  what the photographs say, and the screen itself reads none of them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Hike detail community isolation", .timeLimit(.minutes(1)))
struct HikeDetailCommunityIsolationTests {
    /// Every hike whose button can stand there with nothing in the hike's
    /// columns about the photographs sent from it.
    enum Stage: CaseIterable {
        case neverSent, published, savedFromTheCommunity, unfinished, waiting

        @MainActor
        func configure(_ hike: Hike) {
            hike.photos = [HikePhoto()]
            switch self {
            case .neverSent: break
            case .published:
                hike.communitySubmissionID = "submission-1"
                hike.communityListingID = "listing-1"
            case .savedFromTheCommunity: hike.importedFromListingID = "listing-1"
            case .unfinished:
                hike.communitySubmissionID = "submission-1"
                hike.unqueuedSubmissionID = "submission-1"
            case .waiting: hike.communitySubmissionID = "submission-1"
            }
        }
    }

    @Test("a set of photographs to ask back wakes the button's own view, and not the screen", arguments: Stage.allCases)
    func aSetWakesTheButtonAlone(stage: Stage) async throws {
        let dependencies = try HikeDetailViewEqualityTests.Dependencies()
        let hike = Fixture.hike(in: dependencies.container.mainContext, configure: stage.configure)
        var detail = dependencies.screen(of: hike, interaction: HikeDetailInteraction())
        detail.communityTransport = StubCommunityTransport()
        let form = CommunityFormControl(
            hike: hike,
            appearance: CommunityShareButtonAppearance(.shareable),
            menuHint: "",
            openForm: { /* never tapped */ },
            askForPhotoRemoval: { /* never tapped */ }
        )
        let screen = ObservationCounter { [detail] in _ = detail.communityShareButton }
        let button = ObservationCounter { _ = form.body }

        CommunityPublisher.markSent(hike.photos.map(\.id), by: "set-1", as: .photos, on: hike, at: .now)
        await settleDelegateHop(until: "the button has heard of the set") { button.count > 0 }
        await screen.settle()
        #expect(screen.count == 0)

        // Which the screen does read, so the count above could have risen.
        hike.communityPhotoSubmissionID = "set-1"
        await settleDelegateHop(until: "the screen has heard of the last set") { screen.count > 0 }
    }
}
