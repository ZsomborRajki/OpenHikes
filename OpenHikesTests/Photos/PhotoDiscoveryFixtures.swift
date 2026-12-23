//
//  PhotoDiscoveryFixtures.swift
//  OpenHikesTests
//
//  The stand-ins the discovery suite runs against: a photo library that
//  answers whatever it was built with, a photo store rooted somewhere
//  disposable, and a straight-line walk with a timestamp on every point.
//
//  Kept beside the suite rather than inside it so that what a test reads as is
//  the behaviour it pins, and because a fixture that has to be re-derived in
//  every file is a fixture that drifts. Everything here is `nonisolated` and
//  `Sendable`: the bundle is main-actor isolated, but suites run in parallel
//  and a fixture built in one must be readable from another.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Synchronization
import Testing

#if canImport(UIKit)
import UIKit
#endif

/// A walk of ten evenly spaced, evenly timed points, and the moments along it.
nonisolated enum PhotoDiscoveryFixture {
    static let latitude: Double = 47.6300
    static let longitude: Double = 12.8600
    static let latitudeStep = 0.001
    static let stepSeconds: TimeInterval = 60
    static let stepCount = 10
    /// An arbitrary but fixed moment: mid-2025, so a test never depends on
    /// when it is run.
    static let epochSeconds: TimeInterval = 1_750_000_000
    static let epoch = Date(timeIntervalSince1970: epochSeconds)

    /// Where a photograph stands when its test asks nothing of the place.
    static let spot = CLLocationCoordinate2D(latitude: 47.6, longitude: 12.8) // swiftlint:disable:this no_magic_numbers
    private static let firstCaptureSeconds: TimeInterval = 1_700_000_000

    private static let sampleSide = 8
    /// Degrees: a tenth of a millimetre, far under a fixture's step.
    private static let pinTolerance = 1e-9

    static let route: [RouteCoordinate] = (0..<stepCount).map { index in
        RouteCoordinate(
            latitude: latitude + latitudeStep * Double(index),
            longitude: longitude,
            elevation: nil,
            timestamp: epoch.addingTimeInterval(stepSeconds * Double(index))
        )
    }

    /// The same ten points with no clock on them: a GPX somebody else
    /// recorded or planned, which is what a trail in this app usually is.
    static let unstampedRoute: [RouteCoordinate] = route.map { point in
        RouteCoordinate(
            latitude: point.latitude,
            longitude: point.longitude,
            elevation: nil,
            timestamp: nil
        )
    }

    /// The same walk a degree north, on the same clock: what an edit leaves
    /// a search holding pins from the line before it. Far enough that a pin
    /// from one is plainly not on the other.
    static let movedRoute: [RouteCoordinate] = route.map { point in
        RouteCoordinate(
            latitude: point.latitude + 1,
            longitude: point.longitude,
            elevation: nil,
            timestamp: point.timestamp
        )
    }

    /// Whether `pins` stand on the points `steps` along `route`, in order.
    static func pins(_ pins: [Double?], stand steps: [Int], on route: [RouteCoordinate]) -> Bool {
        pins.count == steps.count && zip(pins, steps).allSatisfy { pin, step in
            pin.map { route[step].latitude.isApproximatelyEqual(to: $0, absoluteTolerance: pinTolerance) } ?? false
        }
    }

    /// The line a fixture walk is along unless a test says otherwise. The same
    /// for ``route`` and ``unstampedRoute``, because a revision reads positions
    /// only.
    static let routeRevision = TrailWalkRecord.routeRevision(of: route)

    /// A finished walk along a route, between two moments expressed in route
    /// steps and covering one stretch of it in metres.
    ///
    /// Along the fixture route unless `routeRevision` names another line, or
    /// none, which is what a walk that was not along the hike's current route
    /// looks like.
    ///
    /// Inserted by the caller, which is also where the relationship to the
    /// hike is set: a walk reaches its hike through `hike`, and a walk built
    /// without one would be a row no ``Hike/walkPhotoTimelines`` ever sees.
    static func walk(
        hikeID: UUID,
        fromStep: Double,
        toStep: Double,
        covering stretch: ClosedRange<Double>,
        routeDistanceMeters: Double,
        routeRevision: String? = Self.routeRevision
    ) -> HikeWalk {
        HikeWalk(
            hikeID: hikeID,
            startedAt: date(atStep: fromStep),
            endedAt: date(atStep: toStep),
            activeSeconds: (toStep - fromStep) * stepSeconds,
            coveredIntervals: [stretch.lowerBound, stretch.upperBound],
            furthestDistanceMeters: stretch.upperBound,
            routeDistanceMeters: routeDistanceMeters,
            endReason: .ended,
            routeRevision: routeRevision
        )
    }

    /// A moment expressed in route points rather than in seconds, so a test
    /// says where on the walk it means rather than doing the arithmetic.
    static func date(atStep step: Double) -> Date {
        epoch.addingTimeInterval(stepSeconds * step)
    }

    static func asset(
        _ identifier: String,
        atStep step: Double,
        coordinate: CLLocationCoordinate2D? = nil
    ) -> PhotoLibraryAsset {
        PhotoLibraryAsset(
            localIdentifier: identifier,
            createdAt: date(atStep: step),
            coordinate: coordinate
        )
    }

    /// `count` moments a minute apart, the first of them `offset` seconds after
    /// a fixed one.
    static func captureTimes(_ count: Int, after offset: TimeInterval = 0) -> [Date] {
        (0..<count).map { index in
            Date(timeIntervalSince1970: firstCaptureSeconds + offset + Double(index) * stepSeconds)
        }
    }

    /// The route point `step` along, as the camera would have recorded it.
    static func coordinate(atStep step: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: latitude + latitudeStep * step,
            longitude: longitude
        )
    }

    /// Genuinely decodable bytes — the store asks ImageIO what they are, so
    /// filler would not get past it.
    static func sampleImageData() -> Data {
        #if canImport(UIKit)
        let size = CGSize(width: sampleSide, height: sampleSide)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return image.pngData() ?? Data()
        #else
        return Data()
        #endif
    }
}

/// How a hike's line is replaced under a photo search.
///
/// The two are not the same event. A line written here moves
/// ``Hike/lineRevision`` and lands in the hike's own copy; a line received
/// through another context, as an import of an edit from the hiker's other
/// device is, does neither, and only the store knows of it.
///
/// The one thing in this file on the main actor, because it writes through
/// the hike's own context.
enum PhotoLineEdit: String, CaseIterable, Sendable {
    case here = "here"
    case received = "received"

    func replaceLine(of hike: Hike, with route: [RouteCoordinate]) async throws {
        let context = try #require(hike.modelContext)
        switch self {
        case .here:
            hike.replaceRoute(with: route)
            try context.save()
        case .received:
            try await SelectedLineStoreWatchTests.saveElsewhere(hike.id, in: context.container) { row in
                row.replaceRoute(with: route)
            }
        }
    }
}

/// A photo library that answers whatever it was built with, and remembers what
/// it was asked.
///
/// Counting the calls is half the point: the orderings this feature has to get
/// right are all about *not* asking — no permission prompt on a hike that
/// cannot be matched, no fetch after a refusal — and an assertion that
/// something never happened needs a witness.
///
/// Its access is mutable rather than fixed because permission is not a
/// property of a run: it can be taken away between the prompt and the fetch,
/// and widened by the limited-library picker while the sheet is up. Both are
/// states this flow has to survive, and neither can be staged by a stub that
/// answers the same thing forever.
nonisolated final class StubPhotoLibraryFixture: PhotoLibraryReading {
    struct Calls: Sendable {
        var accessRequests = 0
        var fetches = 0
        var dataReads = 0
        var limitedPickerPresentations = 0
        var lastWindow: ClosedRange<Date>?
    }

    /// Everything this library can be made to answer with, in one box so the
    /// stub is `Sendable` without being immutable.
    private struct State: Sendable {
        var access: PhotoLibraryAccess
        var assets: [PhotoLibraryAsset]
    }

    let unreadable: Set<String>
    /// What the user shares when they are handed the limited-library picker.
    /// Empty stands for closing it without changing anything.
    let assetsSharedByPicker: [PhotoLibraryAsset]
    /// Answers every window with every asset, as a reader that ignored the
    /// window would, so the same photograph comes back for two windows.
    let answersEveryWindow: Bool
    let calls = Mutex(Calls())
    /// The permission prompt, held open: a test can act while the flow is
    /// waiting on the user's answer rather than before or after it.
    private let accessGate: TestGate?
    /// Held at, so a test can arrange something while the flow is genuinely
    /// mid-fetch rather than before or after one.
    private let fetchGate: TestGate?
    /// The same trick one step later: held at the *first* asset an import
    /// reads, so a test can act while the copy loop is genuinely part-way
    /// through rather than before or after it. One-shot, like the gate itself
    /// — every read after the first goes straight through.
    private let dataGate: TestGate?
    /// The one asset ``dataGate`` holds, for a test that wants the photos
    /// before it to have landed. `nil` holds whichever is read first.
    private let dataGateIdentifier: String?
    private let state: Mutex<State>

    init(
        access: PhotoLibraryAccess = .granted,
        assets: [PhotoLibraryAsset] = [],
        unreadable: Set<String> = [],
        assetsSharedByPicker: [PhotoLibraryAsset] = [],
        answersEveryWindow: Bool = false,
        accessGate: TestGate? = nil,
        fetchGate: TestGate? = nil,
        dataGate: TestGate? = nil,
        dataGateIdentifier: String? = nil
    ) {
        self.unreadable = unreadable
        self.assetsSharedByPicker = assetsSharedByPicker
        self.answersEveryWindow = answersEveryWindow
        self.accessGate = accessGate
        self.fetchGate = fetchGate
        self.dataGate = dataGate
        self.dataGateIdentifier = dataGateIdentifier
        state = Mutex(State(access: access, assets: assets))
    }

    var access: PhotoLibraryAccess { state.withLock(\.access) }

    /// Stands for the user turning this app's photo access off in Settings
    /// while the app is looking through their library.
    func revokeAccess() {
        state.withLock { state in
            state.access = .denied
            state.assets = []
        }
    }

    /// Answers with the access as it stands once the gate, if any, opens —
    /// what the user chose when the prompt went away.
    func requestAccess() async -> PhotoLibraryAccess {
        calls.withLock { $0.accessRequests += 1 }
        await accessGate?.wait()
        return access
    }

    func currentAccess() -> PhotoLibraryAccess { access }

    func assets(takenIn window: ClosedRange<Date>) async -> [PhotoLibraryAsset] {
        calls.withLock { calls in
            calls.fetches += 1
            calls.lastWindow = window
        }
        await fetchGate?.wait()
        let assets = state.withLock(\.assets)
        return answersEveryWindow ? assets : assets.filter { window.contains($0.createdAt) }
    }

    // swiftlint:disable async_without_await
    /// Presents nothing; records that it was asked, and shares whatever this
    /// stub was built to share.
    ///
    /// The presenter is ignored on purpose — a test has no screen, so it has
    /// no view controller, and a presenter with no anchor is exactly what the
    /// shipping reader refuses to present from.
    @MainActor
    func presentLimitedLibraryPicker(from _: LimitedLibraryPresenter) async {
        calls.withLock { $0.limitedPickerPresentations += 1 }
        state.withLock { current in
            current.assets += assetsSharedByPicker
        }
    }

    @concurrent
    func thumbnail(
        for localIdentifier: String,
        maxPixelSize: Int
    ) async -> LoadedPhotoImage? {
        nil
    }

    @concurrent
    func imageData(for localIdentifier: String) async -> Data? {
        calls.withLock { $0.dataReads += 1 }
        if dataGateIdentifier == nil || dataGateIdentifier == localIdentifier { await dataGate?.wait() }
        guard !unreadable.contains(localIdentifier) else { return nil }
        return PhotoDiscoveryFixture.sampleImageData()
    }
    // swiftlint:enable async_without_await
}

/// A photo store with its own directory, removed when the test ends.
///
/// Never `HikePhotoStore.shared`: both unit bundles are hosted by the app, so
/// it is running and writing into the real one while these suites read.
nonisolated final class PhotoStoreSandbox: Sendable {
    let root: URL
    let store: HikePhotoStore

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "photo-discovery-\(UUID().uuidString)",
                isDirectory: true
            )
        store = HikePhotoStore(storageRoot: root)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// Attaches a photograph for each capture time, its picture in this store,
    /// and returns those that were kept.
    @MainActor
    @discardableResult func add(
        capturedAt times: [Date],
        to hike: Hike,
        at coordinate: (Int) -> CLLocationCoordinate2D? = { _ in PhotoDiscoveryFixture.spot },
        origin: HikePhoto.Origin = .own
    ) async -> [HikePhoto] {
        let data = PhotoDiscoveryFixture.sampleImageData()
        var added: [HikePhoto] = []
        for (index, captured) in times.enumerated() {
            let spot = coordinate(index)
            guard let photo = await Task.detached(priority: .userInitiated, operation: { [store] in
                store.store(data, capturedAt: captured, coordinate: spot, origin: origin)
            }).value else { continue }
            hike.photos.append(photo)
            added.append(photo)
        }
        return added
    }
}

/// How many photographs a sandbox held on disk each time a photo import read
/// its hike, so a test can tell whether the read that decides a pin came
/// after the photograph's bytes were written (#1280).
nonisolated final class PhotoReadsAgainstDisk: Sendable {
    private let sandbox: PhotoStoreSandbox
    private let counts = Mutex<[Int]>([])

    init(_ sandbox: PhotoStoreSandbox) {
        self.sandbox = sandbox
    }

    /// One entry per read of the hike, in the order they ran.
    var photosOnDisk: [Int] { counts.withLock { $0 } }

    /// `fetch`, once the photographs on disk have been counted.
    func counting(
        _ fetch: @escaping @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?
    ) -> @Sendable (ModelContext, PersistentIdentifier) throws -> Hike? {
        { context, id in
            let count = HikePhotoImportTests.fileCount(in: self.sandbox.store.directory)
            self.counts.withLock { $0.append(count) }
            return try fetch(context, id)
        }
    }
}
