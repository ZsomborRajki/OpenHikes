//
//  SeededWatchFixture.swift
//  OpenHikesWatch
//
//  A watch with a phone's worth of state on it, and no phone, for a simulator
//  that has none paired.
//
//  The payloads are the real types, handed to ``WatchModel`` directly, or the
//  screens would draw what no phone can send. The position is a coordinate off
//  the seeded route run through the real ``WatchRouteTracker``, as a fix is.
//
//  The recording is not a real one: a workout session started now reads zero,
//  and a screenshot wants a walk four kilometers in.
//

#if DEBUG
import Foundation
import OpenHikesShared

/// The state a `--ui-test-*` launch asked the watch to be in, applied by
/// ``WatchModel/applySeededFixture()``.
@MainActor
struct SeededWatchFixture {
    /// Real walks around the seeded route's valley, since they are in a store
    /// listing.
    private static let names = [
        "Rinnkendlsteig",
        "Kührointalm and Back",
        "Malerwinkel Loop",
        "Jenner Summit",
        "Hintersee to Klausbachtal",
        "Obersee and Röthbachfall",
        "Soleleitungsweg",
        "Grünstein via the Kühroint",
        "Watzmannhaus Approach",
        "Almbachklamm",
        "Hochkalter Ridge",
        "Wimbachgries",
    ]

    /// Stable, so that two launches of one frame show the same trail.
    private static func identifier(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "6F1B7C3A-0000-4000-8000-%012d", index))
            // Unreachable: the format is a well-formed UUID.
            ?? UUID()
    }

    /// The one the trail screens open, and the list's first row. Exposed for
    /// `WatchRootView`, whose body may not read the model.
    static var openTrail: (id: UUID, name: String) { (openTrailID, names[0]) }

    private static let openTrailID = identifier(1)

    let library: WatchLibraryDigest
    let trail: WatchTrailPackage?
    let position: WatchRouteTracker.Position?
    let recording: (phase: WatchRecorder.Phase, stats: WatchWalkAccumulatorSnapshot)?
    let heartRateBPM: Double?
    let phoneRecording: WatchPhoneRecording?
    let queuedWalkCount: Int

    init(configuration: WatchLaunchEnvironment.Configuration) {
        library = Self.library(count: configuration.seededTrailCount)
        trail = configuration.holdsTrail ? Self.trail : nil
        position = configuration.followFraction.flatMap { Self.position(at: $0) }
        recording = configuration.watchRecording.map(Self.recording(_:))
        // A heart rate comes from a workout session, so only with a recording.
        heartRateBPM = configuration.watchRecording == nil ? nil : Self.seededHeartRateBPM
        phoneRecording = configuration.phoneRecording.map(Self.phoneRecording(_:))
        queuedWalkCount = configuration.queuedWalkCount
    }

    // MARK: The library

    private static func library(count: Int) -> WatchLibraryDigest {
        guard count > 0 else { return .empty }
        let hikes = (0..<min(count, names.count)).map { index in
            let shape = dayShapes[index % dayShapes.count]
            return SharedHikeSummary(
                id: identifier(index + 1),
                name: names[index],
                date: sentAt.addingTimeInterval(Double(index) * -daysBetweenWalks * secondsPerDay),
                distanceMeters: shape.distanceMeters,
                durationSeconds: shape.durationSeconds
            )
        }
        return WatchLibraryDigest(hikes: hikes, sentAt: sentAt)
    }

    /// A fixed morning, not `.now`, because the rows print a date and two
    /// screenshots have to be comparable.
    private static let sentAt = Date(timeIntervalSince1970: fixtureEpoch)
    /// 2026-09-06, the morning the seeded GPX sets off on.
    private static let fixtureEpoch = 1_788_768_000.0
    private static let secondsPerDay = 86_400.0
    private static let daysBetweenWalks = 9.0
    private static let seededHeartRateBPM = 118.0

    private struct DayShape {
        let distanceMeters: Double
        let durationSeconds: TimeInterval
    }

    /// Text for the reason ``SeededWatchRoute/table`` is.
    private static let dayShapes: [DayShape] = """
        10600 17100
        7400 11700
        3200 4500
        12900 21600
        6100 9900
        9800 15300
        4500 6300
        8200 13500
        """
        .split(separator: "\n")
        .compactMap { row in
            let field = row.split(separator: " ")
            guard field.count == 2,
                  let distance = Double(field[0]),
                  let duration = Double(field[1])
            else { return nil }
            return DayShape(distanceMeters: distance, durationSeconds: duration)
        }

    // MARK: The trail

    private static var trail: WatchTrailPackage {
        WatchTrailPackage(
            hikeID: openTrailID,
            title: names[0],
            // The app's own default green.
            tintHex: "#1B7F3B",
            totalDistanceMeters: SeededWatchRoute.totalDistanceMeters,
            points: SeededWatchRoute.points,
            elevationGainMeters: SeededWatchRoute.elevationGainMeters,
            elevationLossMeters: SeededWatchRoute.elevationLossMeters,
            sentAt: sentAt
        )
    }

    private static func position(at fraction: Double) -> WatchRouteTracker.Position? {
        let points = SeededWatchRoute.points
        guard points.count > 1 else { return nil }
        var tracker = WatchRouteTracker(trail)
        let index = min(Int((Double(points.count - 1) * fraction).rounded()), points.count - 1)
        let point = points[index]
        // East, so that the offset is the same size wherever on the route it
        // lands.
        let offset = offRouteMeters / (metersPerDegreeLongitude * cos(point.latitude * .pi / 180))
        return tracker.advance(
            latitude: point.latitude,
            longitude: point.longitude + offset,
            courseDegrees: nil
        )
    }

    /// Inside ``WatchRouteTracker/matchThresholdMeters``, so the screen reads
    /// "On", and not zero, which no receiver reports.
    private static let offRouteMeters = 12.0
    private static let metersPerDegreeLongitude = 111_320.0

    // MARK: The recordings

    private static let walkedMeters = 4180.0
    private static let walkedSeconds = 5460.0
    private static let climbedMeters = 342.0
    private static let keptFixes = 1143

    private static func recording(
        _ state: WatchLaunchEnvironment.RecordingState
    ) -> (phase: WatchRecorder.Phase, stats: WatchWalkAccumulatorSnapshot) {
        let stats = WatchWalkAccumulatorSnapshot(
            distanceMeters: walkedMeters,
            activeSeconds: walkedSeconds,
            elevationGainMeters: climbedMeters,
            averageSpeedMetersPerSecond: walkedMeters / walkedSeconds,
            fixCount: keptFixes
        )
        return (state == .paused ? .paused : .recording, stats)
    }

    private static func phoneRecording(
        _ state: WatchLaunchEnvironment.RecordingState
    ) -> WatchPhoneRecording {
        WatchPhoneRecording(
            state: state == .paused ? .paused : .recording,
            elapsedSeconds: walkedSeconds,
            distanceMeters: walkedMeters,
            trailName: names[0],
            isTrailNameStale: false,
            updatedAt: .now
        )
    }
}

extension WatchRecorder {
    /// Puts a recording on the screen without starting a session or a location
    /// feed. Nothing here can be stopped: ``stop()`` would write a walk with no
    /// fixes in it, and the frames never press it.
    func applySeededRecording(_ phase: Phase, stats snapshot: WatchWalkAccumulatorSnapshot) {
        self.phase = phase
        stats.update(from: snapshot)
    }
}
#endif
