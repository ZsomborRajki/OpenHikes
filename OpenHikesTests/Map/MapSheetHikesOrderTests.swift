//
//  MapSheetHikesOrderTests.swift
//  OpenHikesTests
//
//  Whether the library's list is drawn in a new order when the figures it
//  sorts by arrive. A climb is kept in the device-local store, which the
//  list's `@Query` does not follow, so only the list's own revision says that
//  one has.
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
    @Test("a list by climb is arranged again once the climbs are measured")
    func arrangesAgainWhenTheClimbsArrive() async throws {
        let stage = try await HikeListElevationStage(hostingTheList: false)
        defer { stage.close() }
        // The highest climb on the oldest hike, so a list with nothing
        // measured yet has it last.
        let steepest = try #require(stage.hikes.last)
        for (index, hike) in stage.hikes.enumerated() {
            hike.date = Date(timeIntervalSinceReferenceDate: -Double(index) * 86_400)
        }
        steepest.tintHex = "#FF0000"
        try stage.container.mainContext.save()

        let hosted = try HostedWindow(list(selecting: steepest, in: stage.container))
        defer { hosted.dismiss() }

        await hosted.settle(until: "the climbs to be measured") {
            stage.hikes.allSatisfy { $0.climbMeters != nil }
        }
        await hosted.settle(until: "the steepest hike to be drawn first") {
            selectedRow(in: hosted.window) == 0
        }
        #expect(selectedRow(in: hosted.window) == 0)
    }

    private func list(selecting hike: Hike, in container: ModelContainer) -> some View {
        let defaults = Scratch.defaults()
        let settings = StoredSettings(defaults: defaults)
        settings.setHikeListSort(HikeListSort.hilliest.rawValue)
        return MapSheetHikes(
            searchText: "",
            isSearchFocused: false,
            isCompact: false,
            completer: SearchCompleter(),
            recorder: HikeRecorder(container: container, automaticallyRecovers: false),
            walkSession: TrailWalkSession(context: ModelContext(container)),
            community: CommunityBrowser(transport: nil, blockList: .scratch()),
            review: CommunityReviewQueue(transport: nil),
            settings: settings,
            history: ShownHistory(),
            selectedHike: hike,
            onOpen: { _ in /* unused */ },
            onSelectResult: { _ in /* unused */ },
            onSelectCompletion: { _ in /* unused */ },
            onSubmitQuery: { /* unused */ },
            onSelectListing: { _, _ in /* unused */ },
            onDelete: { _, _ in /* unused */ },
            onImport: { /* unused */ }
        )
        .modelContainer(container)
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
