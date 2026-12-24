//
//  HikeActivityFigureTests.swift
//  OpenWidgetTests
//
//  How the Live Activity's figures are laid out: the small ones on one line, each
//  of them whole or left out, under a headline at its full size.
//

@testable import OpenHikesShared
import SwiftUI
import Testing

@Suite("Hike activity figures")
@MainActor
struct HikeActivityFigureTests {
    private typealias State = HikeActivityAttributes.ContentState

    private static let recording = HikeActivityAttributes.recording(
        sessionID: UUID(),
        title: "Morning walk",
        tintHex: "#34C759",
        startedAt: .distantPast
    )

    /// What the banner has on the narrowest phone, on an iPhone 18 Pro and on the
    /// widest.
    nonisolated private static let widths: [CGFloat] = [311, 342, 376]
    /// The largest is the largest the system draws an activity in.
    nonisolated private static let typeSizes: [DynamicTypeSize] = [.large, .xxxLarge]

    /// As wide as each of them gets.
    private static let figures = [
        TrailWidgetMetric(kind: .remaining, value: "123 km"),
        TrailWidgetMetric(kind: .timeLeft, value: "27 hr, 45 min"),
        TrailWidgetMetric(kind: .currentElevation, value: "10,000 ft"),
    ]

    private static func image(of view: some View, width: CGFloat? = nil) throws -> UIImage {
        try #require(ImageRenderer(content: view.frame(width: width, alignment: .leading)).uiImage)
    }

    private static func banner(_ state: State, typeSize: DynamicTypeSize) -> some View {
        HikeActivityLockScreenView(attributes: recording, state: state, isStale: false)
            .environment(\.dynamicTypeSize, typeSize)
    }

    /// The system cuts off a panel that is too tall.
    @Test("the banner is no taller for three small figures than for one", arguments: widths, typeSizes)
    func smallFiguresTakeOneLine(width: CGFloat, typeSize: DynamicTypeSize) throws {
        let one = State(distanceMeters: 4200, elevationGainMeters: 320)
        let three = State(
            distanceMeters: 4200,
            elevationGainMeters: 320,
            averageSpeedMetersPerSecond: 1.17,
            pointCount: 812
        )
        let expected = try Self.image(of: Self.banner(one, typeSize: typeSize), width: width).size.height
        let height = try Self.image(of: Self.banner(three, typeSize: typeSize), width: width).size.height
        #expect(height == expected)
    }

    /// Cut short, "10,000 ft" reads as another height.
    @Test("a row with no room for its last figures draws the ones before them, whole", arguments: 1...3)
    func smallFiguresAreWholeOrLeftOut(count: Int) throws {
        let fitting = HikeActivityMetricRow(metrics: Array(Self.figures.prefix(count)))
        var room = try Self.image(of: fitting).size.width
        if count < Self.figures.count {
            // A point short of what the next figure needs.
            let next = HikeActivityMetricRow(metrics: Array(Self.figures.prefix(count + 1)))
            room = try Self.image(of: next).size.width - 1
        }
        let row = HikeActivityMetricRow(metrics: Self.figures)
        let drawn = try Self.image(of: row, width: room).pngData()
        #expect(try drawn == Self.image(of: fitting, width: room).pngData())
    }

    /// Offered no more than its own height, the headline shrank to fit it.
    @Test("a running recording's distance is as large as with height to spare", arguments: widths, typeSizes)
    func headlineKeepsItsSize(width: CGFloat, typeSize: DynamicTypeSize) throws {
        // Updated so long ago that its clock has run out, and stands still between
        // the two pictures.
        let state = State(distanceMeters: 4200, elevationGainMeters: 320, updatedAt: .distantPast)
        let banner = Self.banner(state, typeSize: typeSize)
        let drawn = try Self.image(of: banner, width: width)
        let roomy = banner
            .frame(width: width, height: drawn.size.height + 20, alignment: .top)
            .frame(height: drawn.size.height, alignment: .top)
            .clipped()
        #expect(try drawn.pngData() == Self.image(of: roomy, width: width).pngData())
    }
}
