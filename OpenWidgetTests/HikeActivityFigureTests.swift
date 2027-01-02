//
//  HikeActivityFigureTests.swift
//  OpenWidgetTests
//
//  How the Live Activity's figures are laid out: the small ones on one line, each
//  of them whole or left out, under a headline at its full size, and what a refused
//  Resume and a long status may take of the room.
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
        tintHex: "#34C759"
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

    private static func image(
        of view: some View,
        width: CGFloat? = nil,
        height: CGFloat? = nil,
        scale: CGFloat = 1
    ) throws -> UIImage {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height, alignment: .leading))
        renderer.scale = scale
        return try #require(renderer.uiImage)
    }

    private static func banner(_ state: State, typeSize: DynamicTypeSize) -> some View {
        HikeActivityLockScreenView(attributes: recording, state: state, isStale: false)
            .environment(\.dynamicTypeSize, typeSize)
    }

    /// The system cuts off a panel that is too tall.
    @Test("the banner is no taller for wide figures, and more of them", arguments: widths, typeSizes)
    func figuresKeepToTheirLines(width: CGFloat, typeSize: DynamicTypeSize) throws {
        let short = State(distanceMeters: 4200, elevationGainMeters: 320)
        let long = State(
            distanceMeters: 123_400,
            elevationGainMeters: 3048,
            averageSpeedMetersPerSecond: 3.4,
            pointCount: 98_765,
            elapsedSeconds: 100_000
        )
        let expected = try Self.image(of: Self.banner(short, typeSize: typeSize), width: width).size.height
        let height = try Self.image(of: Self.banner(long, typeSize: typeSize), width: width).size.height
        #expect(height == expected)
    }

    /// Cut short, "10,000 ft" reads as another height.
    @Test("a row with no room for its last figures draws the ones before them, whole", arguments: 0..<3)
    func smallFiguresAreWholeOrLeftOut(count: Int) throws {
        let row = HikeActivityMetricRow(metrics: Self.figures)
        let fitting = HikeActivityMetricRow(metrics: Array(Self.figures.prefix(count)))
        let next = HikeActivityMetricRow(metrics: Array(Self.figures.prefix(count + 1)))
        let room = try Self.image(of: next).size.width

        // With all the room the next figure needs it is drawn, and a point short of
        // that it is not.
        let height: CGFloat = 40
        let whole = try Self.image(of: row, width: room, height: height).pngData()
        #expect(try whole == Self.image(of: next, width: room, height: height).pngData())
        #expect(try whole != Self.image(of: fitting, width: room, height: height).pngData())
        let short = try Self.image(of: row, width: room - 1, height: height).pngData()
        #expect(try short == Self.image(of: fitting, width: room - 1, height: height).pngData())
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

    /// A figure cut short loses its last digit, "12:3…", and then two that differ in
    /// that digit alone are drawn the same.
    @Test("both headline figures are whole beside a refused Resume", arguments: widths, typeSizes)
    func refusedResumeLeavesTheFiguresWhole(width: CGFloat, typeSize: DynamicTypeSize) throws {
        func picture(meters: Double, seconds: TimeInterval) throws -> Data? {
            let state = State(
                distanceMeters: meters,
                runState: .paused,
                elapsedSeconds: seconds,
                controlRefusal: .needsPreciseLocation
            )
            return try Self.image(of: Self.banner(state, typeSize: typeSize), width: width).pngData()
        }
        let shown = try picture(meters: 123_400, seconds: 45_296)
        #expect(try shown != picture(meters: 125_400, seconds: 45_296))
        #expect(try shown != picture(meters: 123_400, seconds: 45_297))
    }

    /// With no limit, the sentence makes the largest text's panel as tall as the system
    /// allows, and taller in a language where it is longer.
    @Test("a refused Resume makes the banner no taller", arguments: widths, typeSizes)
    func refusalKeepsTheBannerToItsHeight(width: CGFloat, typeSize: DynamicTypeSize) throws {
        func height(_ refusal: HikeActivityControlRefusal?, seconds: TimeInterval) throws -> CGFloat {
            let state = State(
                distanceMeters: 4200,
                elevationGainMeters: 320,
                runState: .paused,
                elapsedSeconds: seconds,
                controlRefusal: refusal
            )
            // A phone's own scale: at 1 the lines round to whole points, and a
            // shrunk figure's can add up to one more.
            return try Self.image(of: Self.banner(state, typeSize: typeSize), width: width, scale: 3).size.height
        }
        for seconds: TimeInterval in [0, 45_296] {
            #expect(try height(.needsPreciseLocation, seconds: seconds) <= height(nil, seconds: seconds))
        }
    }

    private static func controls(_ refusal: HikeActivityControlRefusal?, saysRefusal: Bool) throws -> CGSize {
        try image(of: HikeActivityControls(
            subject: recording.subject,
            state: State(distanceMeters: 4200, runState: .paused, controlRefusal: refusal),
            tint: .green,
            saysRefusal: saysRefusal
        )).size
    }

    /// Between the headline figures, the opened island has no width for the sentence.
    @Test("a refused Resume widens the buttons by its sentence's width at most, and not at all without it")
    func refusalKeepsToItsWidth() throws {
        let buttons = try Self.controls(nil, saysRefusal: false)
        #expect(try Self.controls(.needsPreciseLocation, saysRefusal: false) == buttons)
        #expect(try Self.controls(.needsPreciseLocation, saysRefusal: true).width <= HikeActivityLayout.refusalWidth)
    }

    /// Beside the buttons there is no room for it, and with a second line the largest
    /// text's runs out of the panel.
    @Test("the foot of the opened island says a refusal, on one line", arguments: typeSizes)
    func islandSaysARefusal(typeSize: DynamicTypeSize) throws {
        func height(_ refusal: HikeActivityControlRefusal?) throws -> CGFloat {
            let state = State(
                distanceMeters: 4200,
                elevationGainMeters: 320,
                runState: .paused,
                controlRefusal: refusal
            )
            let bottom = HikeActivityExpandedBottom(
                presentation: Self.recording.presentation(for: state, isStale: false),
                attributes: Self.recording,
                state: state
            )
            return try Self.image(of: bottom.environment(\.dynamicTypeSize, typeSize), width: 311).size.height
        }
        let caption = Text(verbatim: "Settings").font(.caption2).environment(\.dynamicTypeSize, typeSize)
        let line = try Self.image(of: caption).size.height
        let added = try height(.needsPreciseLocation) - height(nil)
        #expect(added > 0)
        #expect(added < 2 * line)
    }

    /// The Smart Stack's cell, and the banner beside a refused Resume's sentence on the
    /// narrowest phone and on an iPhone 18 Pro.
    nonisolated private static let headerWidths: [CGFloat] = [140, 161, 192]

    @Test("a status is whole, on one line", arguments: headerWidths, typeSizes)
    func statusKeepsToItsLine(width: CGFloat, typeSize: DynamicTypeSize) throws {
        func header(_ status: String?) throws -> UIImage {
            var presentation = Self.recording.presentation(for: State(distanceMeters: 4200), isStale: false)
            presentation.title = "Morning walk around the lake"
            presentation.statusLabel = status
            let row = HikeActivityHeader(presentation: presentation, tint: .green)
                .environment(\.dynamicTypeSize, typeSize)
            return try Self.image(of: row, width: width)
        }
        let line = try header(nil).size.height
        for status in ["Paused", "Szüneteltetve", "Az útvonalon kívül"] {
            let shown = try header(status)
            // The capsule and the glyphs differ by a few points; a second line is ten or more.
            #expect(shown.size.height < line + 6, "\(status)")
            // One that runs off the edge loses its last letter.
            #expect(try shown.pngData() != header(status.dropLast() + "o").pngData(), "\(status)")
        }
    }
}
