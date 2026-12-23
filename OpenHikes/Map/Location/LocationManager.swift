//
//  LocationManager.swift
//  OpenHikes
//
//  Streams the user's location through a `CLLocationManager` delegate, and not
//  `CLLocationUpdate.liveUpdates()`, which stalls after the first fix when the
//  Simulator's location is driven by `simctl location ... start`.
//

import CoreLocation
import Foundation
import Observation

/// A fix accepted for route matching.
nonisolated struct RouteFix {
    let coordinate: CLLocationCoordinate2D
    /// In metres. A walk weighs a turn against it: see
    /// `TrailWalkCoverage.direction`.
    let horizontalAccuracy: CLLocationAccuracy
    /// In degrees from true north, or `nil` when the fix carries none worth
    /// trusting. Tells the outbound leg of a trail from the return one.
    let course: CLLocationDirection?
    /// When the receiver took the fix, up to
    /// ``LocationFixPolicy/foregroundMaximumAge`` before it is read here, so
    /// that this feed's evidence can be ordered against the background one's.
    let timestamp: Date
}

nonisolated enum LocationFixPolicy {
    static let foregroundMaximumAge: TimeInterval = 30
    static let backgroundMaximumAge: TimeInterval = 5 * 60
    private static let futureTimestampTolerance: TimeInterval = 5

    /// Below this a receiver's course is noise: a phone lying still reports
    /// one, and it wanders. It is under even a slow uphill walk.
    static let minimumCourseSpeed: CLLocationSpeed = 0.5

    /// A course less certain than this says nothing about which way along a
    /// trail someone is walking.
    static let maximumCourseAccuracy: CLLocationDirectionAccuracy = 45

    /// The direction of travel a fix carries, or `nil` for none worth trusting.
    /// One rule for the foreground and background feeds, or the app and its
    /// widget could report different percentages of one trail.
    static func course(of location: CLLocation) -> CLLocationDirection? {
        guard location.speed >= minimumCourseSpeed, location.course >= 0 else { return nil }
        // Negative means the receiver reported no accuracy, as simulated fixes
        // and many recorded tracks do, and not that the course is bad.
        if location.courseAccuracy >= 0, location.courseAccuracy > maximumCourseAccuracy { return nil }
        return location.course
    }

    static func accepts(
        _ location: CLLocation,
        maximumAge: TimeInterval,
        maximumHorizontalAccuracy: CLLocationAccuracy? = nil,
        now: Date = .now
    ) -> Bool {
        guard CLLocationCoordinate2DIsValid(location.coordinate),
              location.horizontalAccuracy >= 0 else { return false }

        let age = now.timeIntervalSince(location.timestamp)
        guard age >= -futureTimestampTolerance, age <= maximumAge else { return false }

        if let maximumHorizontalAccuracy,
           location.horizontalAccuracy > maximumHorizontalAccuracy { return false }
        return true
    }
}

/// The slice of `CLLocationManager` the foreground feed needs, for a suite to
/// stand in for.
protocol ForegroundLocationSource: AnyObject {
    var foregroundAuthorizationStatus: CLAuthorizationStatus { get }
    var foregroundDelegate: CLLocationManagerDelegate? { get set }

    var desiredAccuracy: CLLocationAccuracy { get set }
    var distanceFilter: CLLocationDistance { get set }

    func requestWhenInUseAuthorization()
    func startUpdatingLocation()
    func stopUpdatingLocation()
}

extension CLLocationManager: ForegroundLocationSource {
    var foregroundAuthorizationStatus: CLAuthorizationStatus { authorizationStatus }

    var foregroundDelegate: CLLocationManagerDelegate? {
        get { delegate }
        set { delegate = newValue }
    }
}

@Observable
final class LocationManager: NSObject {
    /// Nonisolated, because letting go of the last reference off the main
    /// actor, as Swift Testing's pool can, would otherwise trap in
    /// `MainActor.assumeIsolated`.
    nonisolated deinit { /* intentionally empty */ }

    private(set) var coordinate: CLLocationCoordinate2D?

    /// Whether there has been a fix this launch. Written once, so a SwiftUI
    /// body can read it without joining the fix feed, as reading ``coordinate``
    /// would.
    private(set) var hasFix = false

    /// Where the hiker last moved appreciably: the first fix, the first after
    /// each return to the foreground, and otherwise one both ``moveMeters`` and
    /// ``moveInterval`` on from the last.
    ///
    /// Up to ``LocationFixPolicy/backgroundMaximumAge`` old when it is taken,
    /// so nothing that shows where the hiker stands on the map reads it.
    private(set) var lastMove: CLLocation?

    /// Handed each ``lastMove`` as it is written.
    @ObservationIgnored var didMove: (CLLocation) -> Void = { _ in /* nobody to tell */ }

    /// What CoreLocation allows this app, held so that a screen can say why
    /// location does not work. It changes when the hiker answers a prompt or
    /// visits Settings, so a SwiftUI body may read it.
    private(set) var authorizationStatus: CLAuthorizationStatus

    /// Whether only Settings can bring location back. `.restricted` is the same
    /// as `.denied` from here.
    var isAccessDenied: Bool {
        authorizationStatus == .denied || authorizationStatus == .restricted
    }

    /// Whether the app may use location while it is closed. The grant is the
    /// app's, so the Settings switch reads it here: ``BackgroundTrailTracker``
    /// cannot make its own answer observable.
    var hasAlwaysAccess: Bool {
        authorizationStatus == .authorizedAlways
    }

    @ObservationIgnored private var latestLocation: CLLocation?

    @ObservationIgnored private let manager: any ForegroundLocationSource
    private static let baselineDesiredAccuracy = kCLLocationAccuracyNearestTenMeters
    /// CoreLocation delivers only once the hiker has moved this far, so
    /// standing still produces nothing, and walking a fix every twenty seconds
    /// or so.
    private static let baselineDistanceFilter: CLLocationDistance = 25
    /// How far a move is. Short of `TrailWalkPolicy.gapBoundMeters` by enough
    /// for the filter above and some bends: a walk does not count the ground
    /// between two matches further apart than that.
    static let moveMeters: CLLocationDistance = 400
    /// The least time between two moves. Without it a car would move the
    /// weather's subject every few hundred metres.
    static let moveInterval: TimeInterval = 5 * 60
    /// Whether the map has asked for a feed. Nothing turns the receiver on
    /// before that, because the authorization prompt comes with it.
    private var updatesRequested = false
    private var isUpdating = false
    /// Whether the scene is in front. The authorization callback cannot stand
    /// in for this: a grant made in Settings arrives while the app is in the
    /// background.
    @ObservationIgnored private var isForeground = true
    /// Whether the next fix is a move wherever it is, because the app has been
    /// away. Set by ``stop()``.
    @ObservationIgnored private var nextFixIsMove = false
    @ObservationIgnored private let clock: @Sendable () -> Date

    init(
        manager: (any ForegroundLocationSource)? = nil,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        let source = manager ?? CLLocationManager()
        self.manager = source
        self.clock = clock
        // Read before the delegate is assigned, so that a body built in the
        // same turn does not see `.notDetermined` for a grant settled long ago.
        authorizationStatus = source.foregroundAuthorizationStatus
        super.init()
        self.manager.foregroundDelegate = self
        self.manager.desiredAccuracy = Self.baselineDesiredAccuracy
        self.manager.distanceFilter = Self.baselineDistanceFilter
    }

    /// Starts updating, and asks for When In Use access on first use.
    func start() {
        updatesRequested = true
        isForeground = true
        reconcile()
        if authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Stops the receiver when the scene leaves the foreground. Nothing else
    /// would: a `CLLocationManager` stops when it is deallocated, and this one
    /// lives for the process. The feeds meant to outlive the foreground have
    /// managers of their own.
    func stop() {
        isForeground = false
        nextFixIsMove = true
        reconcile()
    }

    /// Starts the receiver again after ``stop()``.
    ///
    /// Never prompts before the map has asked, because the scene can become
    /// active first. After that it does: a grant can lapse to `.notDetermined`
    /// under a live process, as "Allow Once" does, and nothing else would ask
    /// before the next launch.
    func resume() {
        isForeground = true
        reconcile()
        if updatesRequested, authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// The feed's one rule: the receiver runs while the map has asked for it,
    /// the scene is in front and access is granted.
    ///
    /// Every entry point changes its own input and calls this. Deciding
    /// separately would let a grant made in Settings start the GPS behind a
    /// backgrounded app.
    private func reconcile() {
        let status = manager.foregroundAuthorizationStatus
        authorizationStatus = status
        let shouldUpdate = updatesRequested && isForeground && Self.isAuthorized(status)
        guard shouldUpdate != isUpdating else { return }
        isUpdating = shouldUpdate
        if shouldUpdate {
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
        }
    }

    private static func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
        #if os(macOS)
        status == .authorizedAlways
        #elseif os(visionOS)
        status == .authorizedWhenInUse
        #else
        status == .authorizedWhenInUse || status == .authorizedAlways
        #endif
    }

    private func publish(_ location: CLLocation) {
        let now = clock()
        noteMove(to: location, at: now)
        guard LocationFixPolicy.accepts(
            location,
            maximumAge: LocationFixPolicy.foregroundMaximumAge,
            now: now
        ) else { return }
        latestLocation = location

        let next = location.coordinate
        // `CLLocationCoordinate2D` is not `Equatable`, so Observation would
        // wake every reader for a repeat, and the first fix after a `resume()`
        // can be one.
        if let coordinate, coordinate.latitude == next.latitude, coordinate.longitude == next.longitude { return }
        coordinate = next
        hasFix = true
    }

    /// Writes ``lastMove`` if `location` is one.
    ///
    /// Takes a fix too old for ``coordinate``: a position from a few minutes
    /// ago is close enough for a forecast, and often all there is at first.
    /// Never one older than a fix already taken, which would put the hiker back
    /// where they were.
    private func noteMove(to location: CLLocation, at now: Date) {
        guard isForeground, LocationFixPolicy.accepts(
            location,
            maximumAge: LocationFixPolicy.backgroundMaximumAge,
            now: now
        ) else { return }
        if let latestLocation, location.timestamp <= latestLocation.timestamp { return }
        if let lastMove {
            let elapsed = location.timestamp.timeIntervalSince(lastMove.timestamp)
            let hasMoved = elapsed >= Self.moveInterval && location.distance(from: lastMove) >= Self.moveMeters
            guard hasMoved || (nextFixIsMove && elapsed > 0) else { return }
        }
        nextFixIsMove = false
        lastMove = location
        didMove(location)
    }

    /// The current fix, if it is certain enough for the caller's matching.
    /// Position and course come from one `CLLocation`, so that they are of one
    /// moment.
    func routeFix(maximumHorizontalAccuracy: CLLocationAccuracy) -> RouteFix? {
        guard let latestLocation,
              LocationFixPolicy.accepts(
                latestLocation,
                maximumAge: LocationFixPolicy.foregroundMaximumAge,
                maximumHorizontalAccuracy: maximumHorizontalAccuracy,
                now: clock()
              ) else { return nil }
        return RouteFix(
            coordinate: latestLocation.coordinate,
            horizontalAccuracy: latestLocation.horizontalAccuracy,
            course: LocationFixPolicy.course(of: latestLocation),
            timestamp: latestLocation.timestamp
        )
    }

    /// ``coordinate`` as a sequence: the current one when iteration starts,
    /// then the latest each time a fix is published. Emits nothing while the
    /// hiker stands still, so the hike screen's follow loop sleeps through a
    /// rest.
    var fixes: some AsyncSequence<CLLocationCoordinate2D?, Never> & Sendable {
        observedValues { self.coordinate }
    }
}

extension LocationManager: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        onMainActor { [weak self] in self?.publish(location) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onMainActor { [weak self] in self?.reconcile() }
    }
}
