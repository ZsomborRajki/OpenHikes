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

        let hosted = try HostedWindow(try list(selecting: steepest, in: stage.container))
        defer { hosted.dismiss() }

        await hosted.settle(until: "the climbs to be measured") {
            stage.hikes.allSatisfy { $0.climbMeters != nil }
        }
        await hosted.settle(until: "the steepest hike to be drawn first") {
            selectedRow(in: hosted.window) == 0
        }
        #expect(selectedRow(in: hosted.window) == 0)
    }

    private func list(selecting hike: Hike, in container: ModelContainer) throws -> some View {
        let defaults = try #require(UserDefaults(suiteName: "MapSheetHikesOrderTests-\(UUID().uuidString)"))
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
        let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return rows.firstIndex { row in
            isRed(picture, at: CGPoint(x: row.minX + 3, y: row.midY))
        }
    }

    private func collectionView(in view: UIView) -> UICollectionView? {
        if let found = view as? UICollectionView { return found }
        return view.subviews.lazy.compactMap(collectionView(in:)).first
    }

    /// Draws the one pixel into a bitmap of known layout.
    private func isRed(_ picture: UIImage, at point: CGPoint) -> Bool {
        guard let pixel = picture.cgImage?.cropping(to: CGRect(origin: point, size: CGSize(width: 1, height: 1)))
        else { return false }
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &rgba,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(rgba[0]) - Int(rgba[1]) > 40
    }
}
