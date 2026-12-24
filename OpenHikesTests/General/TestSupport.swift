//
//  TestSupport.swift
//  OpenHikesTests
//
//  Fixtures, sandboxes and test doubles shared across the suites.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Synchronization
import Testing

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum Fixture {
    nonisolated private enum RidgeRoute {
        static let startTimestamp: TimeInterval = 1_750_000_000
        static let longitude: Double = -122.0300
        static let lat1: Double = 37.3300
        static let lat2: Double = 37.3320
        static let lat3: Double = 37.3340
        static let lat4: Double = 37.3360
        static let lat5: Double = 37.3380
        static let lat6: Double = 37.3400
        static let ele1: Double = 100
        static let ele2: Double = 150
        static let ele3: Double = 220
        static let ele4: Double = 180
        static let ele5: Double = 260
        static let ele6: Double = 240
        static let secondsPerStep: Double = 60
    }

    nonisolated private enum LoopRoute {
        static let centerLatitude: Double = 47.6300
        static let centerLongitude: Double = 12.8600
        static let radius: Double = 0.0045 // ~500 m
        static let stepCount: Int = 36
        static let baseElevation: Double = 600
        static let elevationAmplitude: Double = 40
    }

    nonisolated private enum OutAndBackRoute {
        static let startLatitude: Double = 47.6300
        static let startLongitude: Double = 12.8600
        static let stepCount: Int = 20
        static let latStepSize: Double = 0.0005 // ~56 m per step
        static let eleStepSize: Double = 8
        static let baseElevation: Double = 600
    }

    nonisolated private enum AntimeridianRoute {
        static let latitude1: Double = -17.70
        static let longitude1: Double = 179.95
        static let latitude2: Double = -17.71
        static let longitude2: Double = -179.95
    }

    nonisolated private static func makeRidgeRoute() -> [RouteCoordinate] {
        let start = Date(timeIntervalSince1970: RidgeRoute.startTimestamp)
        let points: [(Double, Double, Double)] = [
            (RidgeRoute.lat1, RidgeRoute.longitude, RidgeRoute.ele1),
            (RidgeRoute.lat2, RidgeRoute.longitude, RidgeRoute.ele2),
            (RidgeRoute.lat3, RidgeRoute.longitude, RidgeRoute.ele3),
            (RidgeRoute.lat4, RidgeRoute.longitude, RidgeRoute.ele4),
            (RidgeRoute.lat5, RidgeRoute.longitude, RidgeRoute.ele5),
            (RidgeRoute.lat6, RidgeRoute.longitude, RidgeRoute.ele6),
        ]
        return points.enumerated().map { index, point in
            RouteCoordinate(
                latitude: point.0,
                longitude: point.1,
                elevation: point.2,
                timestamp: start.addingTimeInterval(Double(index) * RidgeRoute.secondsPerStep)
            )
        }
    }

    /// Six points over ~1.1 km due north, one a minute, climbing and dipping
    /// twice.
    nonisolated static let ridgeRoute: [RouteCoordinate] = makeRidgeRoute()

    nonisolated private static func makeLoopRoute() -> [RouteCoordinate] {
        let center = CLLocationCoordinate2D(latitude: LoopRoute.centerLatitude, longitude: LoopRoute.centerLongitude)
        let radius = LoopRoute.radius
        var points = (0..<LoopRoute.stepCount).map { step -> RouteCoordinate in
            let angle = Double(step) / Double(LoopRoute.stepCount) * 2 * .pi
            return RouteCoordinate(
                latitude: center.latitude + radius * cos(angle),
                longitude: center.longitude + radius * sin(angle) / cos(center.latitude * .pi / 180),
                elevation: LoopRoute.baseElevation + LoopRoute.elevationAmplitude * sin(angle * 2)
            )
        }
        points.append(points[0]) // close the loop
        return points
    }

    /// A ~500 m-radius loop whose last point repeats its first, so that a fix
    /// near the start matches both ends of the route.
    nonisolated static let loopRoute: [RouteCoordinate] = makeLoopRoute()

    nonisolated private static func makeOutAndBackRoute() -> [RouteCoordinate] {
        let returnLegOffset = 1e-5
        let outbound = (0..<OutAndBackRoute.stepCount).map { step in
            RouteCoordinate(
                latitude: OutAndBackRoute.startLatitude + Double(step) * OutAndBackRoute.latStepSize,
                longitude: OutAndBackRoute.startLongitude,
                elevation: OutAndBackRoute.baseElevation + Double(step) * OutAndBackRoute.eleStepSize
            )
        }
        let returning = outbound.dropLast().reversed().map { point in
            RouteCoordinate(
                latitude: point.latitude,
                longitude: point.longitude + returnLegOffset,
                elevation: point.elevation
            )
        }
        return outbound + returning
    }

    /// A trail that walks out to a turning point and back along the same path.
    ///
    /// The return leg is offset by well under a meter, as a second pass really
    /// is, so which leg is closest to a fix at the trailhead is sampling noise.
    /// Mirrored exactly, the earlier leg would win by iteration order alone and
    /// hide a wrong choice.
    nonisolated static let outAndBackRoute: [RouteCoordinate] = makeOutAndBackRoute()

    /// A ~10 km walk in Fiji across ±180°: the widest possible span where
    /// longitude is read as a plain `min`/`max` interval.
    nonisolated static let antimeridianRoute: [CLLocationCoordinate2D] = [
        CLLocationCoordinate2D(latitude: AntimeridianRoute.latitude1, longitude: AntimeridianRoute.longitude1),
        CLLocationCoordinate2D(latitude: AntimeridianRoute.latitude2, longitude: AntimeridianRoute.longitude2),
    ]

    nonisolated static func coordinates(_ route: [RouteCoordinate]) -> [CLLocationCoordinate2D] {
        route.map(\.clCoordinate)
    }

    /// `configure` runs after the insert, and has to: ``Hike``'s device-local
    /// passthroughs (`autoSavedTileKeys`) need a context, and silently drop a
    /// write without one.
    static func hike(
        in context: ModelContext,
        title: String = "Ridge Loop",
        route: [RouteCoordinate] = ridgeRoute,
        configure: (Hike) -> Void = { _ in /* no-op */ }
    ) -> Hike {
        let profile = RouteProfile(route: route)
        let hike = Hike(
            title: title,
            distanceMeters: profile.distances.last ?? 0,
            route: route
        )
        context.insert(hike)
        configure(hike)
        return hike
    }

    /// Fails the test, at the caller's line, when there is none.
    nonisolated static func hike(
        _ id: UUID,
        in context: ModelContext,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Hike {
        var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try #require(try context.fetch(descriptor).first, sourceLocation: sourceLocation)
    }

    static func modelContainer() throws -> ModelContainer {
        try ModelContainer.openHikes(isStoredInMemoryOnly: true)
    }

    static func modelContext() throws -> ModelContext {
        ModelContext(try modelContainer())
    }

    private enum TileImageConstants {
        static let tilePoints: Double = 256.0
        // periphery:ignore - read only from the `canImport(AppKit)` branch
        // below, which this iOS-only build never compiles.
        static let bitsPerSample: Int = 8
        // periphery:ignore - as above.
        static let samplesPerPixel: Int = 4
    }

    /// A tile at the size providers serve, for a question 1×1 answers wrongly,
    /// such as what a decoded tile costs in memory.
    static func fullSizeTileImage(scale: CGFloat = 2) -> TileImage? {
        let points = TileImageConstants.tilePoints
        #if canImport(UIKit)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: CGSize(width: points, height: points), format: format).image { context in
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: points, height: points))
        }
        #elseif canImport(AppKit)
        let pixels = Int(points * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: TileImageConstants.bitsPerSample,
            samplesPerPixel: TileImageConstants.samplesPerPixel,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        let image = NSImage(size: CGSize(width: points, height: points))
        image.addRepresentation(rep)
        return image
        #else
        return nil
        #endif
    }

    nonisolated static func tileImage() -> TileImage? {
        let size = CGSize(width: 1, height: 1)
        #if canImport(UIKit)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.green.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        #elseif canImport(AppKit)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.green.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.unlockFocus()
        return image
        #else
        return nil
        #endif
    }
}

/// A tile's bytes. Auto-save moves the bytes a fetch cached, so a test that
/// wants a tile savable puts these where the fetch would have.
nonisolated enum TileStore {
    /// Decodable, because tests read tiles back through `TileCache`.
    static let tileData: Data = {
        guard let image = Fixture.tileImage() else { return Data() }
        #if canImport(UIKit)
        return image.pngData() ?? Data()
        #elseif canImport(AppKit)
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return Data() }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) ?? Data()
        #else
        return Data()
        #endif
    }()

    static var tileByteCount: Int64 { Int64(tileData.count) }
}

/// One test's private copy of the tile pipeline. The `shared` cache writes into
/// the host app's real directories, and the `shared` store has one active hike
/// for the whole process.
///
/// `TileCache` keeps its directory names and its key-to-filename mapping
/// private, so both are restated here and change with it.
nonisolated final class TileSandbox: Sendable {
    private enum Constants {
        static let secondsPerDay: Double = 86_400
    }

    let root: URL
    let cache: TileCache
    let store: AutoSaveTileStore

    /// - Parameters:
    ///   - reachable: seeds the cache's connectivity flag, which here never
    ///     follows the machine's own connection.
    ///   - scripted: answers every request through ``StubTileProtocol``, whose
    ///     script is cleared here: write it after making the sandbox, and end
    ///     the test with ``tearDown()``. Off leaves the standard transport,
    ///     for the suites that place files by hand.
    ///   - mutationKeyLimit: how many per-key deletion versions the cache
    ///     holds before compacting them into its epoch.
    ///   - vectorSource: what the vector providers are drawn from. Without
    ///     one an `osm` key fetches its raster tile alone.
    ///   - vectorArchives: the same as a holder of its own, for a suite that
    ///     reads the tile server's manifest. It wins over `vectorSource`.
    ///   - power: the power state the fetch policy sees, never the process's.
    ///     Evaluated afresh each time the cache asks.
    ///   - countryArchives: the downloaded countries, asked before any server.
    ///   - relief: where the heights are read for the providers that shade
    ///     their relief. Without it they are drawn with none.
    init(
        reachable: Bool = true,
        scripted: Bool = false,
        mutationKeyLimit: Int = TileCache.mutationKeyVersionLimit,
        vectorSource: VectorTileSource? = nil,
        vectorArchives: VectorTileArchives? = nil,
        power: @autoclosure @escaping @Sendable () -> PowerState = PowerState(),
        countryArchives: OfflineCountryArchives? = nil,
        relief: ReliefSquares? = nil
    ) {
        if scripted { StubTileProtocol.reset() }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tilesandbox-\(UUID().uuidString)", isDirectory: true)
        cache = TileCache(
            storageRoot: root,
            sessionConfiguration: scripted ? StubTileProtocol.sessionConfiguration() : nil,
            monitorsNetwork: false,
            mutationKeyLimit: mutationKeyLimit,
            vectorArchives: vectorArchives ?? vectorSource.map { source in
                VectorTileArchives(source: source, providerIDs: TileProvider.vectorProviderIDs)
            },
            countryArchives: countryArchives,
            relief: relief,
            readPower: power
        )
        store = AutoSaveTileStore(tileCache: cache)
        if !reachable { cache.setReachable(false) }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// Clears a `scripted` sandbox's responses, which are process-wide.
    func tearDown() {
        StubTileProtocol.reset()
    }

    private func fileName(for key: String) -> String {
        key.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "@", with: "_")
    }

    /// Where a tile fetched to draw the map lands.
    func browsedFile(for key: String) -> URL {
        root.appendingPathComponent("OSMTiles", isDirectory: true).appendingPathComponent(fileName(for: key))
    }

    /// Where a tile kept for offline use lands.
    func savedFile(for key: String) -> URL {
        root.appendingPathComponent("OSMTilesSaved", isDirectory: true).appendingPathComponent(fileName(for: key))
    }

    func isBrowsed(_ key: String) -> Bool {
        FileManager.default.fileExists(atPath: browsedFile(for: key).path)
    }

    func isSaved(_ key: String) -> Bool {
        FileManager.default.fileExists(atPath: savedFile(for: key).path)
    }

    func browse(key: String) throws {
        try place(in: browsedFile(for: key))
    }

    func save(key: String) throws {
        try place(in: savedFile(for: key))
    }

    func place(in file: URL, agedByDays days: Double = 0) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try TileStore.tileData.write(to: file, options: .atomic)
        if days > 0 {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -days * Constants.secondsPerDay)],
                ofItemAtPath: file.path
            )
        }
    }

    /// Eviction goes by modification date, which is when a tile was last
    /// fetched.
    func age(key: String, byDays days: Double) throws {
        for file in [browsedFile(for: key), savedFile(for: key)]
        where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -days * Constants.secondsPerDay)],
                ofItemAtPath: file.path
            )
        }
    }
}

/// Counts the redraws a call site asks the widget-reload seam for.
///
/// `WidgetCenter` reports no reload, and a test of ``TrailWidgetReload`` alone
/// would pass with a call site that goes around it, and so around the
/// recording gate.
nonisolated final class WidgetReloadSpy: Sendable {
    private let granted = Mutex(0)

    var reload: TrailWidgetReload {
        TrailWidgetReload { self.granted.withLock { $0 += 1 } }
    }

    /// The redraws the gate granted: a refusal never reaches the spy.
    var count: Int { granted.withLock { $0 } }
}

/// Whether this process can reach the App Group container the widget's payload
/// lives in. Without it the feed suites skip, and ``SuitePrecondition`` decides
/// whether that is acceptable.
nonisolated enum SharedStoreProbe {
    static var isAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID) != nil
    }
}

/// Preconditions a suite can't create for itself.
///
/// A run that skipped a suite prints the same "all tests passed" as one that
/// ran it. Strict mode records the missing precondition as a failure; without
/// it the gap is only printed.
///
/// Turn it on with either
///
/// ```sh
/// xcodebuild test … "SWIFT_ACTIVE_COMPILATION_CONDITIONS=\$(inherited) REQUIRE_ALL_SUITES"
/// ```
///
/// or `OPENHIKES_REQUIRE_ALL_SUITES=1` in the scheme's test action. The
/// variable does nothing from a command line, because a simulator-hosted
/// bundle inherits nothing from the shell that launched `xcodebuild`.
enum SuitePrecondition {
    static let strictEnvironmentKey = "OPENHIKES_REQUIRE_ALL_SUITES"

    static var isStrict: Bool {
        #if REQUIRE_ALL_SUITES
        return true
        #else
        return ProcessInfo.processInfo.environment[strictEnvironmentKey] == "1"
        #endif
    }

    static func check(_ isSatisfied: Bool, _ description: String) {
        guard !isSatisfied else { return }
        let message = "Precondition not met: \(description)."
        if isStrict {
            Issue.record(Comment(rawValue: "\(message) The suites depending on it did not run."))
        } else {
            print("⚠︎ Skipped coverage — \(message) Set \(strictEnvironmentKey)=1 to make this a failure.")
        }
    }
}

/// Runs unconditionally: nothing else shows that a conditional suite is absent.
@Suite("Suite preconditions")
struct SuitePreconditionTests {
    @Test("the App Group the widget feeds are written to is reachable")
    func appGroupIsReachable() {
        SuitePrecondition.check(
            SharedStoreProbe.isAvailable,
            "the App Group container \(SharedStore.appGroupID) is unreachable, so the widget feed suites were skipped"
        )
    }
}

/// Runs `work` off the main thread, where the tile pipeline asserts that it is
/// (`assertOffMainThread`), and these suites are main-actor isolated.
///
/// `@concurrent` rather than `Task.detached`, so that a cancelled test cancels
/// the work it is waiting on.
@concurrent
func offMain<T: Sendable>(_ work: @Sendable () throws -> T) async rethrows -> T {
    try work()
}

/// A clock a test moves by hand, instead of sleeping past a real interval.
nonisolated final class TestClock: Sendable {
    private enum Constants {
        static let defaultStartTimestamp: TimeInterval = 1_750_000_000
    }

    private let instant: Mutex<Date>

    init(_ start: Date = Date(timeIntervalSince1970: Constants.defaultStartTimestamp)) {
        instant = Mutex(start)
    }

    var now: Date {
        instant.withLock { $0 }
    }

    func advance(by interval: TimeInterval) {
        instant.withLock { $0 += interval }
    }

    /// Passed straight to the injection points that take `() -> Date`.
    var read: @Sendable () -> Date {
        { [self] in now }
    }
}

/// SplitMix64, so that a test sweeping random values can be run again on the
/// ones that failed it. `OPENHIKES_TEST_SEED` in the environment overrides the
/// seed, which the tests quote in their failure messages.
struct SeededGenerator: RandomNumberGenerator {
    private enum SplitMix64 {
        static let shift1: UInt64 = 30
        static let shift2: UInt64 = 27
        static let shift3: UInt64 = 31
    }

    static let defaultSeed: UInt64 = ProcessInfo.processInfo.environment["OPENHIKES_TEST_SEED"]
        // swiftlint:disable:next no_magic_numbers
        .flatMap(UInt64.init) ?? 0x4F70_656E_5472_6169

    let seed: UInt64
    private var state: UInt64

    init(seed: UInt64 = defaultSeed) {
        self.seed = seed
        state = seed
    }

    mutating func next() -> UInt64 {
        // swiftlint:disable no_magic_numbers
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> SplitMix64.shift1)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> SplitMix64.shift2)) &* 0x94D0_49BB_1331_11EB
        // swiftlint:enable no_magic_numbers
        return z ^ (z >> SplitMix64.shift3)
    }
}

/// A one-shot gate: whoever reaches it waits there until a test opens it.
/// Unlike a sleep or a count of yields, it does not depend on how busy the
/// machine is.
nonisolated final class TestGate: Sendable {
    private enum State {
        case idle
        case opened
        case waiting(CheckedContinuation<Void, Never>)
    }

    private let state = Mutex(State.idle)

    var isHolding: Bool {
        state.withLock { state in
            if case .waiting = state { true } else { false }
        }
    }

    /// Returns at once if the gate has been opened, so a flow that reaches it
    /// late is not held forever.
    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let passStraightThrough = state.withLock { state -> Bool in
                guard case .idle = state else { return true }
                state = .waiting(continuation)
                return false
            }
            if passStraightThrough { continuation.resume() }
        }
    }

    func open() {
        let held = state.withLock { state -> CheckedContinuation<Void, Never>? in
            defer { state = .opened }
            guard case let .waiting(continuation) = state else { return nil }
            return continuation
        }
        held?.resume()
    }
}

/// Keeps one operation resident in a ``SerialAsyncQueue``'s buffer, for a
/// subject that drains the queue repeatedly and has to find it busy each time.
///
/// ``SerialAsyncQueue/drain()`` submits its barrier behind whatever is
/// buffered, so the resident operation runs before every drain returns, and
/// enqueues itself again. A `Task` spinning on `Task.yield()` would have to be
/// scheduled into a window it cannot see.
@MainActor
final class SerialQueueContention {
    private let queue: SerialAsyncQueue
    private let body: @MainActor () -> Void
    private var isRunning = true

    /// `body` runs on the main actor every time the queue reaches the resident
    /// operation.
    init(on queue: SerialAsyncQueue, each body: @escaping @MainActor () -> Void) {
        self.queue = queue
        self.body = body
        rearm()
    }

    /// The operation already resident runs once more, does nothing, and leaves
    /// the queue empty.
    func stop() {
        isRunning = false
    }

    private func rearm() {
        queue.enqueue { [weak self] in
            await MainActor.run {
                guard let self, self.isRunning else { return }
                self.body()
                self.rearm()
            }
        }
    }
}
