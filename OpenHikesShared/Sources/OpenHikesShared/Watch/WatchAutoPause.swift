//
//  WatchAutoPause.swift
//  OpenHikesShared
//
//  Auto-Pause on the watch's own recordings: what `WatchRecorder` does with
//  ``AutoPauseWatch``'s answers.
//
//  It is the phone's rule, so a walk recorded on the wrist is cut where a phone
//  would have cut it. The watch reads no Core Motion and no barometric height,
//  so the rule runs as on a phone whose Motion & Fitness was refused. A silence
//  is called a stop by the fixes before it showing the hiker standing, or by
//  the fix that ends it.
//
//  A pause on the watch keeps the location feed running, because the workout
//  session that keeps the app alive needs it. The fixes delivered during one
//  are held and shown to the rule, and those of the walk away are handed back
//  in order as the first of the next segment.
//
//  Only the app's own pause ends by itself. A relaunch under the workout
//  session HealthKit hands back takes it up again (``resumePause()``): the
//  screen told the hiker that the recording resumes when they walk on, and the
//  watch has no reminder to tell them otherwise, as the phone has. Nothing of
//  the stop's place was kept, so the first fix after the relaunch stands for
//  it.
//

import Foundation

/// One watch recording's Auto-Pause: the rule, the switch, and the fixes held
/// while the app's own pause is in force. Generic over what is held for a fix,
/// so a suite can script plain values.
public struct WatchAutoPause<Location: Sendable>: Sendable {
    /// The walk away from a stop the app paused at.
    public struct Departure: Sendable {
        /// The first fix of the walk away was taken then: resume from there.
        public let since: Date
        /// The fixes of the walk away, oldest first, for the track.
        public let walkedAway: [Location]
        /// Whether the walk away began before the clock called the pause: its
        /// fixes arrived late, and the stop may have been shorter than one. The
        /// cut cannot be undone by then, so the recorder logs it. Whether a
        /// watch in a workout batches its fixes at all is not known.
        public let beganBeforeThePause: Bool
    }

    private struct Held: Sendable {
        let fix: AutoPauseWatch.Fix
        let location: Location
    }

    /// More than a walk away is ever remembered by, with room for the loose
    /// fixes between them: the phone's figure
    /// (`RecordingAutoPause.maximumHeldFixes`).
    static var maximumHeldFixes: Int { 64 }

    private var watch: AutoPauseWatch
    /// The newest fixes of the pause in force, oldest first. An array where the
    /// phone holds a `Deque`, because this package links no dependencies.
    private var held: [Held] = []

    /// Whether the pause in force is one the app made.
    public private(set) var isPaused = false
    /// When the pause in force was called, or `nil` for one taken up after a
    /// relaunch.
    private var calledAt: Date?
    /// Whether the pause in force was taken up after a relaunch and still waits
    /// for a fix to stand for its place.
    private var awaitsPlace = false

    /// The hiker's switch. Turned off, it forgets the place being watched and
    /// any pause the app made.
    public var isEnabled = true {
        didSet { if !isEnabled { reset() } }
    }

    public init(policy: AutoPausePolicy = .standard) {
        watch = AutoPauseWatch(policy: policy)
    }

    /// When ``tick(at:)`` could first call the place being watched a stop, or
    /// `nil` when nothing could be called: the recorder's one timer.
    public var decisionDate: Date? {
        isEnabled && !isPaused ? watch.decisionDate : nil
    }

    /// Shows the rule a fix delivered to a running recording, kept for the
    /// track or not.
    ///
    /// - Returns: when the stop began, if this fix makes one: pause from then.
    ///   The fix is the stop's, and joins no track.
    public mutating func observe(_ fix: AutoPauseWatch.Fix) -> Date? {
        guard isEnabled, !isPaused, case .stopped(let since) = watch.observe(fix) else { return nil }
        return pause(since: since, calledAt: fix.timestamp)
    }

    /// Asks the rule whether the hiker has stopped with no fix to say so.
    ///
    /// - Returns: when the stop began, if it is one now: pause from then.
    public mutating func tick(at now: Date) -> Date? {
        guard isEnabled, !isPaused, case .stopped(let since) = watch.tick(at: now, motion: .unknown) else {
            return nil
        }
        return pause(since: since, calledAt: now)
    }

    /// Takes up the app's pause after a relaunch, from wherever the next fix
    /// good enough to place the hiker is.
    public mutating func resumePause() {
        guard isEnabled else { return }
        reset()
        isPaused = true
        awaitsPlace = true
    }

    /// A fix delivered while the app's own pause is in force.
    ///
    /// - Returns: the walk away, if this fix makes one certain. The pause is
    ///   over then.
    public mutating func hold(_ fix: AutoPauseWatch.Fix, as location: Location) -> Departure? {
        guard isPaused else { return nil }
        held.append(Held(fix: fix, location: location))
        if held.count > Self.maximumHeldFixes { held.removeFirst() }
        if awaitsPlace {
            awaitsPlace = !watch.resumeStop(at: fix)
            return nil
        }
        guard case .departed(let since) = watch.observe(fix) else { return nil }
        let walkedAway = held.filter { $0.fix.timestamp >= since }.map(\.location)
        let beganBeforeThePause = calledAt.map { since < $0 } ?? false
        isPaused = false
        calledAt = nil
        held = []
        return Departure(since: since, walkedAway: walkedAway, beganBeforeThePause: beganBeforeThePause)
    }

    /// Forgets the place being watched and any pause the app made.
    public mutating func reset() {
        isPaused = false
        calledAt = nil
        awaitsPlace = false
        held = []
        watch.reset()
    }

    private mutating func pause(since: Date, calledAt: Date) -> Date {
        isPaused = true
        self.calledAt = calledAt
        held = []
        return since
    }
}
