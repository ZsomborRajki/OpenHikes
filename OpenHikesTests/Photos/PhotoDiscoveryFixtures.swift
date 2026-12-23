//
//  PhotoDiscoveryFixtures.swift
//  OpenHikesTests
//
//  Stand-ins for the photo discovery suites: a photo library that answers
//  whatever it was built with, a photo store with a directory of its own, and a
//  straight walk with a timestamp on every point.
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

nonisolated enum PhotoDiscoveryFixture {
    static let latitude: Double = 47.6300
    static let longitude: Double = 12.8600
    static let latitudeStep = 0.001
    static let stepSeconds: TimeInterval = 60
    static let stepCount = 10
    /// Mid-2025: arbitrary, but fixed.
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

    /// The same points with no clock, as a planned or downloaded GPX has them.
    static let unstampedRoute: [RouteCoordinate] = route.map { point in
        RouteCoordinate(
            latitude: point.latitude,
            longitude: point.longitude,
            elevation: nil,
            timestamp: nil
        )
    }

    /// A degree north of ``route``, on the same clock, so that a pin from one
    /// line is plainly not on the other.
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

    /// The same for ``route`` and ``unstampedRoute``, because a revision reads
    /// positions only.
    static let routeRevision = TrailWalkRecord.routeRevision(of: route)

    /// A finished walk between two moments in route steps, covering one stretch
    /// in meters. A walk that was not along the hike's current route has another
    /// line's `routeRevision`, or none.
    ///
    /// The caller inserts it and sets its `hike`, without which
    /// ``Hike/walkPhotoTimelines`` never sees it.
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

    /// A minute apart, the first of them `offset` seconds after a fixed moment.
    static func captureTimes(_ count: Int, after offset: TimeInterval = 0) -> [Date] {
        (0..<count).map { index in
            Date(timeIntervalSince1970: firstCaptureSeconds + offset + Double(index) * stepSeconds)
        }
    }

    static func coordinate(atStep step: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: latitude + latitudeStep * step,
            longitude: longitude
        )
    }

    /// Decodable, because the store asks ImageIO what the bytes are.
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
/// A line written here moves ``Hike/lineRevision`` and the hike's own copy. One
/// received through another context, as an edit from the hiker's other device
/// is, moves neither, and only the store knows of it.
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

/// A photo library that answers whatever it was built with, and counts what it
/// was asked, because much of this feature is not asking: no prompt on a hike
/// that cannot be matched, no fetch after a refusal.
///
/// Its access can change under a run: the hiker can take it away between the
/// prompt and the fetch, or widen it with the limited-library picker.
nonisolated final class StubPhotoLibraryFixture: PhotoLibraryReading {
    struct Calls: Sendable {
        var accessRequests = 0
        var fetches = 0
        var dataReads = 0
        var limitedPickerPresentations = 0
        var lastWindow: ClosedRange<Date>?
    }

    private struct State: Sendable {
        var access: PhotoLibraryAccess
        var assets: [PhotoLibraryAsset]
    }

    let unreadable: Set<String>
    /// What the hiker shares in the limited-library picker. Empty is closing it
    /// without a change.
    let assetsSharedByPicker: [PhotoLibraryAsset]
    /// Ignores the window, so the same photograph comes back for two of them.
    let answersEveryWindow: Bool
    let calls = Mutex(Calls())
    /// Holds the permission prompt open.
    private let accessGate: TestGate?
    /// Holds a fetch under way.
    private let fetchGate: TestGate?
    /// Held at the first asset an import reads, so a test can act part-way
    /// through the copy. One-shot: every later read goes straight through.
    private let dataGate: TestGate?
    /// The one asset ``dataGate`` holds, so that those before it have landed.
    /// `nil` holds whichever is read first.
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

    /// As turning the app's photo access off in Settings does.
    func revokeAccess() {
        state.withLock { state in
            state.access = .denied
            state.assets = []
        }
    }

    /// The access as it stands once the gate opens, as after a prompt.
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
    /// Presents nothing. The presenter is ignored because a test has no view
    /// controller for it to present from.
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

/// A photo store with a directory of its own: the host app is running, and
/// writes into `HikePhotoStore.shared`.
nonisolated struct PhotoStoreSandbox: Sendable {
    let root = Scratch.path()
    let store: HikePhotoStore

    init() {
        store = HikePhotoStore(storageRoot: root)
    }

    /// One photograph for each capture time. Returns those that were kept.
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

/// How many photographs were on disk each time a photo import read its hike, so
/// a test can tell whether the read that decides a pin came after the
/// photograph's bytes were written.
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
