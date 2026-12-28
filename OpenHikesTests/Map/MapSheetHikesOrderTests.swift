//
//  MapSheetHikesOrderTests.swift
//  OpenHikesTests
//
//  Whether the library's list is drawn in a new order when the figures it
//  sorts by arrive. A climb is kept in the device-local store, which the
//  list's `@Query` does not follow, so only ``LibraryLines/reliefRevision``
//  says that one has.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("The hikes list's order")
struct MapSheetHikesOrderTests {
    @Test("a mirrored recording rises above newer hikes, then returns to date order when it ends")
    func followsDraftsFromElsewhere() async throws {
        let stage = try LibraryLinesStage()
        let context = stage.container.mainContext
        let older = Fixture.hike(in: context, title: "Older") { hike in
            hike.date = .distantPast
            hike.tintHex = "#FF0000"
        }
        _ = Fixture.hike(in: context, title: "Newer")
        try context.save()
        let hosted = try HostedWindow(
            list(by: .newest, selecting: older, over: stage).modelContainer(stage.container)
        )
        defer { hosted.dismiss() }
        await hosted.settle(until: "the older hike to be second") { selectedRow(in: hosted.window) == 1 }
        #expect(selectedRow(in: hosted.window) == 1)

        older.isRecording = true
        try context.save()
        await hosted.settle(until: "the mirrored recording to be pinned") { selectedRow(in: hosted.window) == 0 }
        #expect(selectedRow(in: hosted.window) == 0)

        older.isRecording = false
        try context.save()
        await hosted.settle(until: "the finished recording to return to its place") {
            selectedRow(in: hosted.window) == 1
        }
        #expect(selectedRow(in: hosted.window) == 1)
    }

    @Test("a list by climb is arranged again once the climbs are stored")
    func arrangesAgainWhenTheClimbsArrive() async throws {
        let stage = try LibraryLinesStage()
        // The highest climb on the oldest hike, so a list with nothing stored
        // yet has it last.
        let hikes = (0..<6).map { index in
            Fixture.hike(
                in: stage.container.mainContext,
                title: "Trail \(index)",
                route: Self.line(climbing: 100 + 10 * Double(index))
            ) { hike in
                hike.date = Date(timeIntervalSinceReferenceDate: -Double(index) * 86_400)
            }
        }
        let steepest = try #require(hikes.last)
        steepest.tintHex = "#FF0000"
        try stage.container.mainContext.save()

        let hosted = try HostedWindow(
            list(by: .hilliest, selecting: steepest, over: stage).modelContainer(stage.container)
        )
        defer { hosted.dismiss() }
        await hosted.settle(until: "the list to be drawn") {
            (collectionView(in: hosted.window)?.visibleCells.count ?? 0) > 1
        }
        #expect(selectedRow(in: hosted.window) != 0, "precondition: no climb is stored yet")

        stage.start()
        defer { stage.stop() }
        await hosted.settle(until: "the steepest hike to be drawn first") {
            selectedRow(in: hosted.window) == 0
        }
        #expect(selectedRow(in: hosted.window) == 0)
    }

    /// The lines themselves land a few at a time, so a list that read them
    /// would be drawn again by each batch.
    @Test(
        "new climbs draw a list by climb again once, and a list in any other order not at all",
        arguments: HikeListSort.allCases
    )
    func onlyAListByClimbFollowsTheClimbs(sort: HikeListSort) async throws {
        let stage = try LibraryLinesStage()
        for index in 0...LibraryLines.batchSize {
            _ = Fixture.hike(in: stage.container.mainContext, title: "Trail \(index)", route: Self.line(climbing: 100))
        }
        try stage.container.mainContext.save()
        let list = list(by: sort, selecting: nil, over: stage)
        let passes = ObservationCounter { _ = list.body }

        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the climbs are stored") { stage.library.reliefRevision == 1 }
        await passes.settle()

        #expect(passes.count == (sort == .hilliest ? 1 : 0))
    }

    private static func line(climbing climb: Double) -> [RouteCoordinate] {
        [
            RouteCoordinate(latitude: 47, longitude: 19, elevation: 100),
            RouteCoordinate(latitude: 47.001, longitude: 19, elevation: 100 + climb),
        ]
    }

    private func list(by sort: HikeListSort, selecting hike: Hike?, over stage: LibraryLinesStage) -> MapSheetHikes {
        let container = stage.container
        let defaults = Scratch.defaults()
        let settings = StoredSettings(defaults: defaults)
        settings.setHikeListSort(sort.rawValue)
        return MapSheetHikes(
            searchText: "",
            isSearchFocused: false,
            isCompact: false,
            completer: SearchCompleter(),
            recorder: Fixture.recorder(in: container),
            walkSession: TrailWalkSession(context: ModelContext(container)),
            community: CommunityBrowser(transport: nil, blockList: .scratch()),
            review: CommunityReviewQueue(transport: nil),
            settings: settings,
            history: ShownHistory(),
            libraryLines: stage.library,
            selectedHike: hike,
            onOpen: { _ in /* unused */ },
            onSelectResult: { _ in /* unused */ },
            onSelectCompletion: { _ in /* unused */ },
            onSubmitQuery: { /* unused */ },
            onSelectListing: { _, _ in /* unused */ },
            onDelete: { _, _ in /* unused */ },
            onImport: { /* unused */ }
        )
    }

    /// Which row from the top is drawn as the selected one, read off the
    /// picture: a `List`'s cells say nothing of what is in them.
    private func selectedRow(in window: UIWindow) -> Int? {
        guard let rows = collectionView(in: window)?.visibleCells
            .map({ $0.convert($0.bounds, to: window) })
            .sorted(by: { $0.minY < $1.minY }) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let drawn = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let image = drawn.cgImage, let picture = try? Picture(image) else { return nil }
        return rows.firstIndex { row in
            let point = CGPoint(x: row.minX + 3, y: row.midY)
            // The last cell can reach past the window's foot.
            guard window.bounds.contains(point) else { return false }
            let pixel = picture[Int(point.x), Int(point.y)]
            return pixel.red - pixel.green > 40
        }
    }

    private func collectionView(in view: UIView) -> UICollectionView? {
        if let found = view as? UICollectionView { return found }
        return view.subviews.lazy.compactMap(collectionView(in:)).first
    }
}
