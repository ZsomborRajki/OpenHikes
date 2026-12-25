//
//  HikeDetailCommunityIsolationTests.swift
//  OpenHikesTests
//
//  The community button on a hike's screen offers *Ask for Photo Removal* by
//  what the photographs say, and the screen itself reads none of them. With no
//  line to show, the button holds back nothing but the form that sends it.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

@MainActor
@Suite("Hike detail community isolation", .timeLimit(.minutes(1)))
struct HikeDetailCommunityIsolationTests {
    /// Every hike whose button can stand there with nothing in the hike's
    /// columns about the photographs sent from it.
    enum Stage: CaseIterable {
        case neverSent, published, savedFromTheCommunity, unfinished, waiting

        /// Whether the button opens a form while no photographs were sent.
        var opensForm: Bool { self == .neverSent || self == .savedFromTheCommunity }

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
        let form = formControl(in: detail.communityShareButton)
        #expect((form != nil) == stage.opensForm)
        let screen = ObservationCounter { [detail] in _ = detail.communityShareButton }
        // In a menu the entry is a view of its own, which asks this.
        let button = ObservationCounter {
            if let form { _ = form.body } else { _ = CommunityWithdrawal(contributedPhotosOf: hike) }
        }

        CommunityPublisher.markSent(hike.photos.map(\.id), by: "set-1", as: .photos, on: hike, at: .now)
        await settleDelegateHop(until: "the button has heard of the set") { button.count > 0 }
        await screen.settle()
        #expect(screen.count == 0)

        // Which the screen does read, so the count above could have risen.
        hike.communityPhotoSubmissionID = "set-1"
        await settleDelegateHop(until: "the screen has heard of the last set") { screen.count > 0 }
    }

    /// - Parameter isRead: Whether the line was read and has no points, as one
    ///   whose read failed does, or is not read yet.
    @Test("a hike with no line to show keeps its menu", arguments: Stage.allCases, [false, true])
    func aMenuNeedsNoLine(stage: Stage, isRead: Bool) throws {
        let dependencies = try HikeDetailViewEqualityTests.Dependencies()
        let hike = Fixture.hike(in: dependencies.container.mainContext, configure: stage.configure)
        var detail = dependencies.screen(of: hike, interaction: HikeDetailInteraction())
        detail.communityTransport = StubCommunityTransport()
        if isRead {
            let read = detail.line.show(
                hike,
                selection: dependencies.selectedLine,
                followedBy: dependencies.lineStoreWatch
            )
            detail.line.land(.nothing, from: read)
        }
        try #require(detail.line.current?.route.count == (isRead ? 0 : nil))

        // No photographs sent, a set that waits for review, and one that is live.
        let sets: [(submission: String?, contribution: String?)] = [(nil, nil), ("set-1", nil), ("set-1", "photos-1")]
        for set in sets {
            hike.communityPhotoSubmissionID = set.submission
            hike.communityPhotoContributionID = set.contribution
            let button = detail.communityShareButton
            #expect(isEnabled(button), "\(set)")
            #expect(!isEnabled(button.disabled(true)), "or the check above holds nothing")
            let isFormDisabled = formControl(in: button)?.isFormDisabled ?? false
            #expect(isFormDisabled == (stage == .neverSent), "\(set)")
        }
    }

    /// The control the screen itself draws, and not one made here, so that a
    /// hike given a plain button is found out.
    private func formControl(in view: Any) -> CommunityFormControl? {
        parts(CommunityFormControl.self, of: view).first
    }

    /// What every `disabled(_:)` on `view`, and on a menu's items, comes to.
    private func isEnabled(_ view: some View) -> Bool {
        var isEnabled = true
        for modifier in parts(_EnvironmentKeyTransformModifier<Bool>.self, of: view)
        where modifier.keyPath == \.isEnabled {
            modifier.transform(&isEnabled)
        }
        return isEnabled
    }

    private func parts<Part>(_ type: Part.Type, of view: Any) -> [Part] {
        if let part = view as? Part { return [part] }
        let mirror = Mirror(reflecting: view)
        // Views are values. A model or a service leads round in circles.
        guard mirror.displayStyle != .class else { return [] }
        return mirror.children.flatMap { parts(type, of: $0.value) }
    }
}
