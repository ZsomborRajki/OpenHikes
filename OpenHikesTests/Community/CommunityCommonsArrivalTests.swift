//
//  CommunityCommonsArrivalTests.swift
//  OpenHikesTests
//
//  A curated route's preview while Wikimedia Commons is still answering. The
//  visit says it is looking, then owes the pick, then takes each photograph
//  onto the strip and the map in walking order as it lands, and leaves
//  nothing behind when the answer is a failure. See ``CommonsPhotoArrivals``.
//
//  Hosted the way ``CommunityPreviewSessionTests`` hosts the screen, through
//  the real merged transport, over a Commons stand-in the suite steps one
//  report at a time, so what is asserted between steps is what a hiker would
//  see at that moment.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

@MainActor
@Suite("Community Commons arrivals", .serialized, .timeLimit(.minutes(1)))
struct CommunityCommonsArrivalTests {
    /// Commons, answering a route a step at a time: it waits for the suite to
    /// end the search, reports the pick, lands the second photograph before
    /// the first, and waits for the suite before the first and the last.
    /// Each wait is what keeps the next report from landing before the suite
    /// has looked at the last one.
    nonisolated private final class SteppedCommons: CommonsPhotoSourcing, @unchecked Sendable {
        let photos: [CommonsPhoto]
        /// Throws once the pick has been reported and the suite lets it go
        /// on, as a connection lost before the first thumbnail would.
        let failsAfterPick: Bool
        let searchEnds = AsyncGate()
        let firstLands = AsyncGate()
        let lastStepGoes = AsyncGate()
        /// Yields each time the preview has heard the stand-in up to a step
        /// the suite looks at.
        let checkpoints = AsyncStream<Void>.makeStream()

        init(photos: [CommonsPhoto], failsAfterPick: Bool = false) {
            self.photos = photos
            self.failsAfterPick = failsAfterPick
        }

        @concurrent
        func photos(along route: [RouteCoordinate], downloadingInto directory: URL) async -> [CommonsPhoto] {
            // The preview asks with its reports, which is the question below.
            []
        }

        @concurrent
        func photos(
            along route: [RouteCoordinate],
            downloadingInto directory: URL,
            progress: @Sendable (CommonsRouteProgress) async -> Void
        ) async throws -> [CommonsPhoto] {
            await searchEnds.wait()
            await progress(.picked(photos.count))
            if failsAfterPick {
                checkpoints.continuation.yield()
                await lastStepGoes.wait()
                throw URLError(.networkConnectionLost)
            }
            await progress(.landed(slot: 1, photo: photos[1]))
            checkpoints.continuation.yield()
            await firstLands.wait()
            await progress(.landed(slot: 0, photo: photos[0]))
            checkpoints.continuation.yield()
            await lastStepGoes.wait()
            await progress(.landed(slot: 2, photo: photos[2]))
            return photos
        }

        @concurrent
        func photos(
            in area: CommunitySearchArea,
            avoiding shown: Set<URL>,
            downloadingInto directory: URL
        ) async -> [CommonsPhoto] {
            []
        }
    }

    private static let trail = CuratedTrail(
        relationID: 4242,
        name: "Soleleitensteig",
        tags: ["name": "Soleleitensteig"],
        box: CuratedTrailQuery.BoundingBox(south: 47.6, west: 12.8, north: 47.7, east: 12.9),
        route: Fixture.ridgeRoute
    )

    /// Three photographs standing on the ridge, in walking order.
    private static let photos: [CommonsPhoto] = (0..<3).map { step in
        CommonsPhoto(
            pin: CommunityPhotoPin(capturedAt: .distantPast, coordinate: Fixture.ridgeRoute[step].clCoordinate),
            fileURL: URL(filePath: "/commons-\(step).jpeg"),
            credit: CommonsPhotoCredit(
                author: "Hiker \(step)",
                license: HikePhotoLicense(name: "CC0", url: nil, sourceURL: URL(filePath: "/File:\(step).jpg"))
            )
        )
    }

    let container: ModelContainer
    let browser = CommunityBrowser(transport: nil, blockList: .scratch())
    let presentation = SheetPresentation()
    let listing = CommunityListing(curated: trail, editedAt: .distantPast)

    init() throws {
        container = try Fixture.modelContainer()
        presentation.path = [.communityHike(listing)]
    }

    /// The preview in a window of its own, built as ``MapSheet`` builds it.
    private func host(_ commons: SteppedCommons) throws -> UIWindow {
        let screen = CommunityHikeView(
            session: presentation.communityPreview(of: listing),
            transport: MergedCommunityTransport(
                published: StubCommunityTransport(),
                curated: StubCuratedTrailSource(trails: [Self.trail]),
                commons: commons
            ),
            blockList: .scratch(),
            browser: browser,
            onImport: { _ in /* nowhere to go */ },
            onBlock: { /* nowhere to go */ },
            remainsPushed: { [presentation, listing] in presentation.isPresentingCommunityHike(listing) }
        )
        let scene = try #require(
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first,
            "app-hosted tests run inside the app, which has a scene"
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack { screen }.modelContainer(container)
        )
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    static func takeDown(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    static func detail(of session: CommunityPreviewSession) -> CommunityHikeDetail? {
        guard case .loaded(let detail) = session.phase else { return nil }
        return detail
    }

    @Test("the strip looks, owes the pick, and takes each photograph in walking order as it lands")
    func photographsJoinInWalkingOrder() async throws {
        let commons = SteppedCommons(photos: Self.photos)
        let session = presentation.communityPreview(of: listing)
        let window = try host(commons)
        defer { Self.takeDown(window) }
        var steps = commons.checkpoints.stream.makeAsyncIterator()

        await settleDelegateHop(until: "the route is up, and Commons is being asked") {
            Self.detail(of: session) != nil && session.commonsArrivals?.isSearching == true
        }
        #expect(session.commonsArrivals?.owed.isEmpty == true, "no placeholders before anybody knows how many")

        await commons.searchEnds.open()
        _ = await steps.next()
        // The second landed first, and waits for the one ahead of it.
        #expect(session.commonsArrivals?.owed == 0..<3)
        #expect(Self.detail(of: session)?.commonsPhotos.isEmpty == true)
        #expect(browser.photoPins.isEmpty)

        await commons.firstLands.open()
        _ = await steps.next()
        #expect(Self.detail(of: session)?.commonsPhotos == Array(Self.photos.prefix(2)))
        #expect(session.commonsArrivals?.owed == 2..<3, "the last is still owed, and the spinner still up")
        #expect(browser.photoPins.count == 2, "each photograph's pin stands as soon as it joins the strip")

        await commons.lastStepGoes.open()
        await settleDelegateHop(until: "the answer is in, and nothing says photographs are coming") {
            session.commonsArrivals == nil
        }
        #expect(Self.detail(of: session)?.commonsPhotos == Self.photos)
        #expect(browser.photoPins.count == Self.photos.count)
    }

    @Test("a failure takes the spinner and the placeholders with it, and draws no photograph")
    func failureLeavesNothingBehind() async throws {
        let commons = SteppedCommons(photos: Self.photos, failsAfterPick: true)
        let session = presentation.communityPreview(of: listing)
        let window = try host(commons)
        defer { Self.takeDown(window) }
        var steps = commons.checkpoints.stream.makeAsyncIterator()
        await settleDelegateHop(until: "the route is up, and Commons is being asked") {
            Self.detail(of: session) != nil && session.commonsArrivals != nil
        }

        await commons.searchEnds.open()
        _ = await steps.next()
        #expect(session.commonsArrivals?.owed == 0..<3)

        await commons.lastStepGoes.open()
        await settleDelegateHop(until: "the failure has taken the loading state down") {
            session.commonsArrivals == nil
        }
        #expect(Self.detail(of: session)?.commonsPhotos.isEmpty == true)
        #expect(browser.photoPins.isEmpty)
    }
}
