//
//  AutoPauseWatch.swift
//  OpenHikesShared
//
//  When a recording has stopped at a place, and when it has walked away from
//  it again: the rule Auto-Pause pauses and resumes by, on the phone and on
//  the watch.
//
//  - **A stop is a place, not stillness**, because in a shop a hiker keeps
//    walking. Every position stays inside one small area, with no height
//    gained, for ``AutoPausePolicy/minimumStopSeconds``. Net displacement
//    would not do: on switchbacks a hiker can be 20 m from where they stood
//    five minutes ago, and 40 m higher.
//  - **Backdated both ways**, so that being slow to decide costs nothing.
//    ``AutoPauseWatch/Event/stopped(since:)`` names the moment the stop began,
//    and ``AutoPauseWatch/Event/departed(since:)`` the first fix of the walk
//    away.
//  - **Position decides, motion confirms**, because Motion & Fitness can be
//    refused, and a phone on a pram counts no steps.
//
//  Motion answers two things a position cannot. On a bench no fix may arrive
//  for a whole lunch, and ``AutoPauseWatch/tick(at:motion:)`` calls that
//  silence a stop only when it was still from its start. A tunnel is silent
//  too. And a fix that was carried (a bus, a lift) moves the stop's place with
//  it, until the hiker walks away from wherever they were set down.

import Foundation

/// The thresholds a stop is decided by, a value so that a UI test can ask for
/// a stop of seconds.
///
/// The radius and the minutes are the owner's choice and a first guess, to be
/// settled from recorded stops (``AutoPauseEvidence``).
public struct AutoPausePolicy: Sendable, Equatable {
    /// How long every position has to stay in one area before it is a stop.
    public var minimumStopSeconds: TimeInterval = 5 * 60
    /// How far from where the stop began a position may be and still be at it,
    /// before the fix's own accuracy is allowed for.
    public var stopRadiusMeters: Double = 30
    /// How much height a stop may span. Read only from fixes that carry a
    /// barometric height: a GPS altitude wanders further than this by itself.
    public var stopHeightMeters: Double = 10
    /// The loosest fix that can say where the hiker is. The recorder's own
    /// figure (`RecordingFixPolicy.maximumHorizontalAccuracy`), so a fix that
    /// may join the track is one that may begin or end a stop.
    public var maximumFixAccuracy: Double = 50
    /// How long the fixes in the area have to show the hiker standing before a
    /// silence may be called a stop with no motion answer. The time the
    /// recorder's distance takes to call a hiker stationary
    /// (`MovementThresholds.stationaryInterval`), after which it widens its
    /// filter and the fixes stop.
    public var settledSeconds: TimeInterval = 30
    /// How far apart two fixes ``settledSeconds`` apart may be and still show
    /// the hiker standing: the net displacement the recorder's distance calls
    /// stationary (`MovementThresholds.stationaryNetDisplacement`). A walk
    /// stays in a stop's area for half a minute, and is plainly further.
    public var settledMeters: Double = 15
    /// How long after the last fix motion may take to say the device is still,
    /// for the silence to be still from that fix. Any later, and its first
    /// minutes may have been walked: into a tunnel, and then a halt inside it.
    public var motionLagSeconds: TimeInterval = 60
    /// The longest gap between two fixes of one walk away. A fix older than
    /// this was taken at the stop, not on the way out of it.
    public var departureGapSeconds: TimeInterval = 60
    /// Faster than a person moves on foot (`MovementThresholds`).
    public var maximumOnFootSpeed: Double = 8

    public init() { /* every threshold has its value above */ }

    public static let standard = Self()
}

/// One recording's stops, decided from the fixes it is shown.
public struct AutoPauseWatch: Sendable, Equatable {
    /// What the motion sensors said when a fix was taken.
    public enum Motion: String, Sendable, Equatable {
        /// No answer: refused, unavailable, or not sure.
        case unknown = "unknown"
        case stationary = "stationary"
        case onFoot = "onFoot"
        /// In or on something: a car, a bus, a bicycle.
        case carried = "carried"
    }

    /// A position as the rule reads it. Every delivered fix is one, whether or
    /// not the recorder kept it for the track.
    public struct Fix: Sendable, Equatable {
        public var latitude: Double
        public var longitude: Double
        public var timestamp: Date
        public var horizontalAccuracy: Double
        /// A barometric height, or `nil` for a fix that has none to trust.
        public var elevation: Double?
        /// The speed the fix itself reports, or `nil` when it reports none.
        public var speed: Double?
        public var motion: Motion

        public init(
            latitude: Double,
            longitude: Double,
            timestamp: Date,
            horizontalAccuracy: Double,
            elevation: Double? = nil,
            speed: Double? = nil,
            motion: Motion = .unknown
        ) {
            self.latitude = latitude
            self.longitude = longitude
            self.timestamp = timestamp
            self.horizontalAccuracy = horizontalAccuracy
            self.elevation = elevation
            self.speed = speed
            self.motion = motion
        }
    }

    public enum Event: Sendable, Equatable {
        /// The hiker has been at one place since `since`: pause from there.
        case stopped(since: Date)
        /// The hiker has walked away, and the first fix of that walk was taken
        /// at `since`: resume from there.
        case departed(since: Date)
    }

    /// A place the hiker may be stopping at.
    private struct Candidate: Sendable, Equatable {
        /// The fix every later one has stayed around.
        var anchor: Fix
        /// The fix the newest stretch of standing is measured from.
        var stillSince: Fix
        /// Whether the fixes in the area last showed the hiker standing: no
        /// further from ``stillSince`` than ``AutoPausePolicy/settledMeters``,
        /// at least ``AutoPausePolicy/settledSeconds`` after it.
        var isSettled = false

        init(anchor: Fix) {
            self.anchor = anchor
            stillSince = anchor
        }
    }

    private struct Stop: Sendable, Equatable {
        var place: Fix
        /// The fixes of a walk away that is not yet certain, oldest first:
        /// each further from the place than the one before it.
        var outbound: [Fix] = []
    }

    private enum State: Sendable, Equatable {
        case walking(Candidate?)
        case stopped(Stop)
    }

    /// The most fixes a walk away is remembered by.
    private static let maximumOutboundFixes = 16

    public let policy: AutoPausePolicy
    private var state = State.walking(nil)
    /// The newest fix this watch has taken. Fixes do not always arrive in the
    /// order they were taken; an older one is dropped.
    private var lastObservedAt: Date?
    /// The newest fix good enough to say where the hiker was: where a silence
    /// begins.
    private var lastPlacedAt: Date?
    /// When motion began saying the device is still, with nothing since but
    /// that or no answer, or `nil` while it says otherwise.
    private var stillSince: Date?
    /// Whether motion has said on foot or carried since ``lastPlacedAt``: a
    /// silence only the fix that ends it can decide.
    private var movedSinceFix = false

    public init(policy: AutoPausePolicy = .standard) {
        self.policy = policy
    }

    /// Whether the watch has called a stop that nothing has ended yet.
    public var isStopped: Bool {
        if case .stopped = state { true } else { false }
    }

    /// When ``tick(at:motion:)`` could first call the place being watched a
    /// stop, or `nil` when there is none. The recorder sets its one timer by
    /// this, so a decision does not have to wait for a fix.
    public var decisionDate: Date? {
        guard case .walking(let candidate?) = state else { return nil }
        return candidate.anchor.timestamp.addingTimeInterval(policy.minimumStopSeconds)
    }

    /// Forgets everything: a pause or a resume by hand, or a new recording.
    public mutating func reset() {
        state = .walking(nil)
        lastObservedAt = nil
        lastPlacedAt = nil
        stillSince = nil
        movedSinceFix = false
    }

    /// Takes up a stop called before a relaunch, at `place`: the first fix
    /// after it, because nothing of the stop's own was kept.
    ///
    /// - Returns: whether `place` could stand for it. A loose fix cannot, and
    ///   leaves the watch as it was, for the next.
    @discardableResult public mutating func resumeStop(at place: Fix) -> Bool {
        guard place.horizontalAccuracy > 0,
              place.horizontalAccuracy <= policy.maximumFixAccuracy,
              place.latitude.isFinite,
              place.longitude.isFinite
        else { return false }
        reset()
        lastObservedAt = place.timestamp
        lastPlacedAt = place.timestamp
        state = .stopped(Stop(place: place))
        return true
    }

    /// Shows the watch one fix.
    public mutating func observe(_ fix: Fix) -> Event? {
        guard fix.horizontalAccuracy > 0, fix.latitude.isFinite, fix.longitude.isFinite else { return nil }
        if let lastObservedAt, fix.timestamp <= lastObservedAt { return nil }
        lastObservedAt = fix.timestamp
        if fix.horizontalAccuracy <= policy.maximumFixAccuracy {
            lastPlacedAt = fix.timestamp
            movedSinceFix = false
        }
        hear(fix.motion, at: fix.timestamp)
        switch state {
        case .walking(let candidate): return observeWalking(fix, around: candidate)
        case .stopped(let stop): return observeStopped(fix, at: stop)
        }
    }

    /// Asks whether the place being watched has become a stop with no fix to
    /// say so: the recorder's timer at ``decisionDate``, and each change of
    /// motion.
    public mutating func tick(at now: Date, motion: Motion) -> Event? {
        // Heard before the stop could be called as well as after: a silence
        // walked in its first minutes and halted in later is a tunnel, not a
        // stop.
        hear(motion, at: now)
        guard case .walking(let candidate?) = state,
              now.timeIntervalSince(candidate.anchor.timestamp) >= policy.minimumStopSeconds,
              // A tunnel, a bus, or a shop walked around in with no fix
              // inside: the fix that ends the silence decides, and taking it
              // for a stop now would cut a walk out of the track.
              !movedSinceFix, motion != .onFoot, motion != .carried
        else { return nil }
        // Still from the start of the silence, by motion, or standing before
        // it, by the fixes.
        let stillThroughout = stillSince.flatMap { since in
            lastPlacedAt.map { since.timeIntervalSince($0) <= policy.motionLagSeconds }
        } ?? false
        guard stillThroughout || candidate.isSettled else { return nil }
        return stop(at: candidate.anchor)
    }

    /// Takes in what motion says at `date`, from a change of motion or a fix.
    private mutating func hear(_ motion: Motion, at date: Date) {
        switch motion {
        case .stationary:
            stillSince = stillSince ?? date
        case .onFoot, .carried:
            stillSince = nil
            if let lastPlacedAt, date > lastPlacedAt { movedSinceFix = true }
        // A low-confidence answer ends nothing: Core Motion gives one now and
        // then in the middle of a sit-down.
        case .unknown:
            break
        }
    }

    private mutating func observeWalking(_ fix: Fix, around candidate: Candidate?) -> Event? {
        let canAnchor = fix.horizontalAccuracy <= policy.maximumFixAccuracy
        guard let candidate else {
            if canAnchor { state = .walking(Candidate(anchor: fix)) }
            return nil
        }
        // Somewhere else, or higher or lower: the place being watched was
        // walked through, and the next one may begin here. A loose fix can say
        // the hiker has left, but is no place to stay around.
        if isOutside(fix, of: candidate.anchor) || (canAnchor && hasClimbed(fix, from: candidate.anchor)) {
            state = .walking(canAnchor ? Candidate(anchor: fix) : nil)
            return nil
        }
        // A loose fix that may be inside the area says nothing either way.
        guard canAnchor else { return nil }
        guard fix.timestamp.timeIntervalSince(candidate.anchor.timestamp) >= policy.minimumStopSeconds else {
            state = .walking(holding(candidate, at: fix))
            return nil
        }
        return stop(at: candidate.anchor)
    }

    /// `candidate` once `fix`, inside its area, has been read for standing, as
    /// `RecordingDistanceAccumulator` reads a fix: the net displacement across
    /// at least ``AutoPausePolicy/settledSeconds``, measured again from each
    /// fix that showed the hiker moving.
    private func holding(_ candidate: Candidate, at fix: Fix) -> Candidate {
        guard fix.timestamp.timeIntervalSince(candidate.stillSince.timestamp) >= policy.settledSeconds else {
            return candidate
        }
        var held = candidate
        held.isSettled = distance(from: candidate.stillSince, to: fix) < policy.settledMeters
        if !held.isSettled { held.stillSince = fix }
        return held
    }

    private mutating func stop(at anchor: Fix) -> Event {
        state = .stopped(Stop(place: anchor))
        return .stopped(since: anchor.timestamp)
    }

    private mutating func observeStopped(_ fix: Fix, at stop: Stop) -> Event? {
        // Only a fix that could join the track can start the next segment.
        guard fix.horizontalAccuracy <= policy.maximumFixAccuracy else { return nil }
        var stop = stop
        // Never a step of a walk away. Carried somewhere else, the stop goes
        // with the hiker; carried about inside its area, as in a car at the
        // car park, it stays where it is.
        if isCarried(fix) {
            if isOutside(fix, of: stop.place) { stop.place = fix }
            stop.outbound = []
            state = .stopped(stop)
            return nil
        }
        let away = distance(from: stop.place, to: fix)
        if let last = stop.outbound.last,
           away > distance(from: stop.place, to: last),
           fix.timestamp.timeIntervalSince(last.timestamp) <= policy.departureGapSeconds {
            stop.outbound.append(fix)
            stop.outbound.removeFirst(max(0, stop.outbound.count - Self.maximumOutboundFixes))
        } else {
            stop.outbound = [fix]
        }
        guard isOutside(fix, of: stop.place) else {
            state = .stopped(stop)
            return nil
        }
        state = .walking(nil)
        // The recorder hands the fixes of the walk away back in order, as the
        // first of the next segment, and they are to be read again here.
        lastObservedAt = nil
        return .departed(since: stop.outbound[0].timestamp)
    }

    /// Whether `fix` was plainly taken outside the area around `place`: its
    /// whole circle of uncertainty is clear of it.
    private func isOutside(_ fix: Fix, of place: Fix) -> Bool {
        distance(from: place, to: fix) > policy.stopRadiusMeters + fix.horizontalAccuracy
    }

    private func hasClimbed(_ fix: Fix, from place: Fix) -> Bool {
        guard let height = fix.elevation, let placeHeight = place.elevation else { return false }
        return abs(height - placeHeight) > policy.stopHeightMeters
    }

    /// Motion says so, or the fix's own speed does while motion does not say
    /// the device is still, because a single fix's speed can be a reflection
    /// off a wall.
    private func isCarried(_ fix: Fix) -> Bool {
        fix.motion == .carried
            || (fix.motion != .stationary && (fix.speed ?? 0) > policy.maximumOnFootSpeed)
    }

    private func distance(from start: Fix, to end: Fix) -> Double {
        WatchGeodesy.distanceMeters(
            fromLatitude: start.latitude,
            longitude: start.longitude,
            toLatitude: end.latitude,
            longitude: end.longitude
        )
    }
}
