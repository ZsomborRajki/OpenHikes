//
//  HikeDetailCommunityIsolationTests.swift
//  OpenHikesTests
//
//  The community button on a hike's screen is a view of its own: the screen
//  reads nothing of what the hike has sent, and the button reads none of the
//  photographs, by which it offers *Ask for Photo Removal*. With no line to
//  show, the button holds back nothing but the form that sends it.
//
//  No form is opened here, because a hosted test cannot tap a SwiftUI button.
//  That the screen draws a ``CommunityShareButton`` is what keeps its forms'
//  state out of the screen's body.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

/// A `ScrollViewReader`, whatever it holds. The screen draws its card in the
/// closure of one, which SwiftUI runs as a body of its own.
private protocol ScrollReading {
    func content(with proxy: ScrollViewProxy) -> any View
}

extension ScrollViewReader: ScrollReading {
    func content(with proxy: ScrollViewProxy) -> any View { content(proxy) }
}

/// Only a hosted reader has a proxy to hand out.
private struct ProxyProbe: View {
    let found: (ScrollViewProxy) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            Color.clear.onAppear { found(proxy) }
        }
    }
}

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

    /// The columns the button is drawn from.
    private static let columns: [ReferenceWritableKeyPath<Hike, String?>] = [
        \.communitySubmissionID, \.communityListingID, \.communityPhotoSubmissionID, \.communityPhotoContributionID,
        \.importedFromListingID,
    ]

    @Test("what a hike has sent wakes the button, and not the screen")
    func theButtonAloneReadsWhatWasSent() async throws {
        let dependencies = try HikeDetailViewEqualityTests.Dependencies()
        // A save can wake every reader of a hike.
        dependencies.container.mainContext.autosaveEnabled = false
        let proxy = try await scrollProxy()
        for column in Self.columns {
            let hike = Fixture.hike(in: dependencies.container.mainContext)
            let card = try card(of: hike, from: dependencies, proxy: proxy)
            let drawn = try #require(parts(CommunityShareButton.self, of: card()).first)
            let screen = ObservationCounter { _ = card() }
            let button = ObservationCounter { _ = drawn.body }

            hike[keyPath: column] = "record-1"
            await settleDelegateHop(until: "the button has heard of \(column)") { button.count > 0 }
            await screen.settle()
            #expect(screen.count == 0, "\(column)")

            // Which the screen does read, so the count above could have risen.
            hike.trackDescription = "Boggy after the second bridge."
            await settleDelegateHop(until: "the screen has heard of the notes") { screen.count > 0 }
        }
    }

    @Test("a launch that must not reach CloudKit draws no button")
    func noTransportNoButton() async throws {
        let dependencies = try HikeDetailViewEqualityTests.Dependencies()
        let hike = Fixture.hike(in: dependencies.container.mainContext)
        let card = try card(of: hike, from: dependencies, proxy: try await scrollProxy(), transport: nil)
        #expect(parts(CommunityShareButton.self, of: card()).isEmpty)
    }

    @Test("a set of photographs to ask back wakes the control offering it, not the button", arguments: Stage.allCases)
    func aSetWakesTheControlAlone(stage: Stage) async throws {
        let dependencies = try HikeDetailViewEqualityTests.Dependencies()
        let hike = Fixture.hike(in: dependencies.container.mainContext, configure: stage.configure)
        let share = CommunityShareButton(hike: hike, line: ShownLine(), transport: StubCommunityTransport())
        let form = formControl(in: share.body)
        #expect((form != nil) == stage.opensForm)
        let button = ObservationCounter { _ = share.body }
        // In a menu the entry is a view of its own, which asks this.
        let control = ObservationCounter {
            if let form { _ = form.body } else { _ = CommunityWithdrawal(contributedPhotosOf: hike) }
        }

        CommunityPublisher.markSent(hike.photos.map(\.id), by: "set-1", as: .photos, on: hike, at: .now)
        await settleDelegateHop(until: "the control has heard of the set") { control.count > 0 }
        await button.settle()
        #expect(button.count == 0)

        // Which the button does read, so the count above could have risen.
        hike.communityPhotoSubmissionID = "set-1"
        await settleDelegateHop(until: "the button has heard of the last set") { button.count > 0 }
    }

    /// - Parameter isRead: Whether the line was read and has no points, as one
    ///   whose read failed does, or is not read yet.
    @Test("a hike with no line to show keeps its menu", arguments: Stage.allCases, [false, true])
    func aMenuNeedsNoLine(stage: Stage, isRead: Bool) throws {
        let dependencies = try HikeDetailViewEqualityTests.Dependencies()
        let hike = Fixture.hike(in: dependencies.container.mainContext, configure: stage.configure)
        let line = ShownLine()
        if isRead {
            let read = line.show(hike, selection: dependencies.selectedLine, followedBy: dependencies.lineStoreWatch)
            line.land(.nothing, from: read)
        }
        try #require(line.current?.route.count == (isRead ? 0 : nil))
        let share = CommunityShareButton(hike: hike, line: line, transport: StubCommunityTransport())

        // No photographs sent, a set that waits for review, and one that is live.
        let sets: [(submission: String?, contribution: String?)] = [(nil, nil), ("set-1", nil), ("set-1", "photos-1")]
        for set in sets {
            hike.communityPhotoSubmissionID = set.submission
            hike.communityPhotoContributionID = set.contribution
            let button = share.body
            #expect(isEnabled(button), "\(set)")
            #expect(!isEnabled(button.disabled(true)), "or the check above holds nothing")
            let isFormDisabled = formControl(in: button)?.isFormDisabled ?? false
            #expect(isFormDisabled == (stage == .neverSent), "\(set)")
        }
    }

    /// The card as the screen draws it, built afresh at each call.
    private func card(
        of hike: Hike,
        from dependencies: HikeDetailViewEqualityTests.Dependencies,
        proxy: ScrollViewProxy,
        transport: (any CommunityPublishing)? = StubCommunityTransport()
    ) throws -> () -> any View {
        var detail = dependencies.screen(of: hike, interaction: HikeDetailInteraction())
        detail.communityTransport = transport
        let reader = try #require(parts((any ScrollReading).self, of: detail.body).first)
        return { reader.content(with: proxy) }
    }

    private func scrollProxy() async throws -> ScrollViewProxy {
        var found: ScrollViewProxy?
        let window = try HostedWindow(ProxyProbe { found = $0 })
        defer { window.dismiss() }
        await window.settle(until: "the reader is on screen") { found != nil }
        return try #require(found)
    }

    /// The control the button itself draws, and not one made here, so that a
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
