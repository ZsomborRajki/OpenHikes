//
//  TrailDraftDownloadTests.swift
//  OpenHikesTests
//
//  What the maker asks again once an area has come down.
//
//  ``TrailLegRouterDownloadTests`` holds that the router's own answers give
//  way to a download. These hold that somebody asks it: a leg with no mapped
//  path follows the one an area brings, and no leg is asked about for
//  nothing, because the next question could be Overpass's.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Trail draft over downloaded ground")
struct TrailDraftDownloadTests {
    /// The router and the provider a launch builds, over ground the tile
    /// server has nothing mapped on, and an area that can come down with a
    /// path there. Overpass is out of reach.
    final class Ground {
        /// The two ends of the area's path.
        static let start = CLLocationCoordinate2D(latitude: 47.630, longitude: 12.86)
        static let end = CLLocationCoordinate2D(latitude: 47.631, longitude: 12.86)

        let provider: OverpassTrailGraphProvider
        /// The one the maker and *Edit Route* share.
        let router: OverpassTrailLegRouter
        private let downloads = StubDownloadedSquares()
        private let clock = TestClock()
        private let directory = Scratch.path()

        init(server: any TrailCellFetching = StubTrailCellDatabase()) {
            provider = OverpassTrailGraphProvider(
                directory: directory,
                clock: clock.read,
                squares: TrailGraphSquareLibrary(server: server, downloads: downloads, clock: clock.read),
                transport: { _ in throw URLError(.notConnectedToInternet) }
            )
            router = OverpassTrailLegRouter(provider: provider)
        }

        /// The area comes down.
        func install() {
            clock.advance(by: 60)
            downloads.install(
                OverpassTrailGraphDownloadsTests.square,
                as: OverpassTrailGraphDownloadsTests.name,
                at: clock.now
            )
            clock.advance(by: 60)
        }

        /// A maker already open, drawing over this ground.
        func maker() -> TrailDraftController {
            let maker = TrailDraftController(router: router)
            maker.setEditing(true)
            return maker
        }

        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    /// Draws the leg between the ends of the area's path.
    static func draw(on maker: TrailDraftController) {
        maker.appendWaypoint(at: Ground.start)
        maker.appendWaypoint(at: Ground.end)
    }

    private static func settle(_ maker: TrailDraftController, on snap: TrailLegSnap) async {
        await settleDelegateHop(until: "the first leg to be \(snap)") { maker.draft.legs.first?.snap == snap }
    }

    /// A maker over `router` with one leg drawn, answered in `snap`.
    private static func maker(
        over router: StubTrailLegRouter,
        settledAs snap: TrailLegSnap
    ) async -> TrailDraftController {
        let maker = TrailDraftController(router: router)
        maker.setEditing(true)
        draw(on: maker)
        await settle(maker, on: snap)
        return maker
    }

    /// Has an open maker look for legs to ask about again both ways it does, as
    /// an area opens and as it opens itself, and waits until it has looked.
    private static func hearOfAnArea(_ maker: TrailDraftController) async {
        maker.downloadsDidChange()
        await maker.outdatedCheck?.value
        maker.setEditing(false)
        maker.setEditing(true)
        await maker.outdatedCheck?.value
    }

    /// Draws one more leg, and waits for its answer. Every question goes
    /// through one reader, in order, so any asked before it is counted by then.
    private static func drawAFollowingLeg(
        on maker: TrailDraftController,
        over router: StubTrailLegRouter
    ) async {
        await router.answer(with: .snapped)
        maker.appendWaypoint(at: CLLocationCoordinate2D(latitude: 47.632, longitude: 12.86))
        await settleDelegateHop(until: "the following leg to be answered") { maker.draft.legs.last?.snap == .snapped }
    }

    // MARK: The leg an area brings a path to

    @Test("a leg with no mapped path follows the path of an area that comes down while the maker is open")
    func anAreaComesDownUnderAnOpenMaker() async {
        let ground = Ground()
        let maker = ground.maker()
        Self.draw(on: maker)
        await Self.settle(maker, on: .unmapped(.noPathBetween))

        ground.install()
        maker.downloadsDidChange()

        await Self.settle(maker, on: .snapped)
    }

    @Test("a leg with no mapped path follows the path of an area that came down while the maker was closed")
    func anAreaCameDownBeforeTheMakerOpened() async {
        let ground = Ground()
        let maker = ground.maker()
        Self.draw(on: maker)
        await Self.settle(maker, on: .unmapped(.noPathBetween))
        maker.setEditing(false)

        ground.install()
        maker.downloadsDidChange()
        #expect(maker.draft.legs.map(\.snap) == [.unmapped(.noPathBetween)], "a closed maker asks nothing")
        maker.setEditing(true)

        await Self.settle(maker, on: .snapped)
    }

    /// The leg has no answer to put back as the area opens, and the one on its
    /// way is about the ground from before.
    @Test("a leg still being asked about as an area comes down is asked about again once it is answered")
    func anAreaComesDownUnderAQuestion() async {
        let server = HeldTrailGraphServer(holding: OverpassTrailGraphDownloadsTests.name)
        let ground = Ground(server: server)
        let maker = ground.maker()
        Self.draw(on: maker)
        await server.untilAsked()

        ground.install()
        maker.downloadsDidChange()
        #expect(maker.draft.legs.map(\.snap) == [.routing])
        server.answer()

        await Self.settle(maker, on: .snapped)
    }

    @Test("a leg taken away and put back once an area has come down follows the area's path")
    func aLegPutBackAfterTheArea() async throws {
        let ground = Ground()
        let maker = ground.maker()
        Self.draw(on: maker)
        await Self.settle(maker, on: .unmapped(.noPathBetween))
        let last = try #require(maker.draft.waypoints.last)
        maker.removeStop(id: last.id)
        #expect(maker.draft.legs.isEmpty)

        ground.install()
        maker.downloadsDidChange()
        maker.appendWaypoint(at: Ground.end)

        await Self.settle(maker, on: .snapped)
    }

    /// The router's answer is then about the area's ground, and the maker's is
    /// not.
    @Test("a leg with no mapped path follows the path Edit Route was told of between the same ends")
    func editRouteAskedFirst() async throws {
        let ground = Ground()
        let maker = ground.maker()
        Self.draw(on: maker)
        await Self.settle(maker, on: .unmapped(.noPathBetween))
        let ends = try #require(maker.draft.legs.first?.ends)
        maker.setEditing(false)

        ground.install()
        try #require(await ground.router.route(ends)?.snap == .snapped)
        maker.setEditing(true)

        await Self.settle(maker, on: .snapped)
    }

    // MARK: The legs that are left alone

    /// Put back in a closed maker, it would be asked about at the next opening,
    /// whatever has become of the area by then.
    @Test("a maker that closes before it has heard which legs an area came down over leaves them as they are")
    func closingGivesUpTheCheck() async {
        let router = StubTrailLegRouter(answering: .unmapped(.noPathBetween))
        let maker = await Self.maker(over: router, settledAs: .unmapped(.noPathBetween))
        await router.download()

        maker.downloadsDidChange()
        let check = maker.outdatedCheck
        maker.setEditing(false)
        await check?.value

        #expect(maker.draft.legs.map(\.snap) == [.unmapped(.noPathBetween)])
    }

    @Test("with nothing downloaded, a leg with no mapped path is not asked about again, nor drawn as if it were")
    func nothingDownloadedAsksNothing() async {
        let router = StubTrailLegRouter(answering: .unmapped(.noPathBetween))
        let maker = await Self.maker(over: router, settledAs: .unmapped(.noPathBetween))

        await Self.hearOfAnArea(maker)

        #expect(maker.draft.legs.map(\.snap) == [.unmapped(.noPathBetween)])
        await Self.drawAFollowingLeg(on: maker, over: router)
        #expect(maker.draft.legs.first?.snap == .unmapped(.noPathBetween))
        #expect(await router.askedCount() == 2, "each leg once")
    }

    @Test(
        "an area coming down asks again about no leg but those with no mapped path",
        arguments: [
            .snapped,
            .unmapped(.endpointOffNetwork),
            .unmapped(.noDirections),
            .unmapped(.tooFarApart),
            .refused(.busy),
        ] as [TrailLegSnap]
    )
    func otherAnswersStand(snap: TrailLegSnap) async {
        let router = StubTrailLegRouter(answering: snap)
        let maker = await Self.maker(over: router, settledAs: snap)

        await router.download()
        await Self.hearOfAnArea(maker)

        await Self.drawAFollowingLeg(on: maker, over: router)
        #expect(maker.draft.legs.first?.snap == snap)
        #expect(await router.askedCount() == 2, "each leg once")
    }

    @Test("a leg an area brought no path to says so again, and is asked about once for that area")
    func anAreaWithNoPathAsksOnce() async {
        let router = StubTrailLegRouter(answering: .unmapped(.noPathBetween))
        let maker = await Self.maker(over: router, settledAs: .unmapped(.noPathBetween))

        await router.download()
        maker.downloadsDidChange()
        await settleDelegateHop(until: "the leg to be asked about again") { await router.askedCount() == 2 }
        await Self.settle(maker, on: .unmapped(.noPathBetween))
        await Self.hearOfAnArea(maker)

        await Self.drawAFollowingLeg(on: maker, over: router)
        #expect(maker.draft.legs.first?.snap == .unmapped(.noPathBetween))
        #expect(await router.askedCount() == 3, "the leg before and after the area, and the one that follows")
    }
}
