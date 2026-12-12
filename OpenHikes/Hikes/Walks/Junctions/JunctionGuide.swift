//
//  JunctionGuide.swift
//  OpenHikes
//
//  Junction warnings: a voice, before each fork on the trail being followed,
//  saying which way the trail goes — "Keep left at the fork in 150 meters".
//
//  The off-trail question asks a hiker who has already taken the wrong turn.
//  This is for the turn itself, said while there is still time to take the
//  right one, as navigation apps say it. The trail graph knows where every
//  trail meets another (``TrailJunctionFinder``); the walk knows which line
//  is being followed and which way (``TrailWalkSession``); the announcer
//  decides when each junction is said (``JunctionAnnouncer``), as it does on
//  the watch, which taps instead.
//
//  ## When it runs
//
//  Only while the switch is on and a walk is *following*: not for a trail on
//  screen that nobody is walking, not through a pause, and not beside a
//  recording, which ends any walk. Then it takes fixes of its own, because a
//  warning has to come before the fork whether or not the phone is in a
//  pocket — see `JunctionLocationFeed.swift` for what that costs and why. Off,
//  paused or ended, the feed stops and nothing is said.
//
//  And only while there is something to say. The feed starts once the
//  line's junctions are found, and not for a line with none. A line or a
//  graph that could not be read — offline at a trailhead, with nothing
//  kept — is owed, and asked for again when the hiker is next in the app,
//  or when the downloaded areas open (``downloadsDidChange()``): a walk
//  adopted at launch reads its graph while they are still being opened.
//
//  A graph read with a region missing — the next area not downloaded yet,
//  or out of signal — is partly owed. The junctions it holds are said, and
//  the line is read again until a read covers it all: when the downloads
//  open, and when the app comes to the front if a region could not be
//  fetched, since one past the network's budget only a download can bring.
//  Each read keeps what has been said on the walk
//  (``JunctionAnnouncer/replacingJunctions(with:)``), and each junction
//  found before on ground the new read could not reach, an area deleted or
//  a copy evicted since (``TrailJunctionFinder/find(along:from:keeping:)``).
//  A line read whole is not read again, junctions or none, and a read that
//  finds none stops the feed.
//
//  A hiker more than ``parkOffRouteMeters`` from the line has left it: driven
//  home, most often, with the walk still following, since in a pocket on
//  When In Use nothing else matches it and a walk is abandoned only after
//  hours unmatched. There the feed is parked until the app comes to the
//  front, where the walk's own feeds say whether it still is one.
//
//  ## The switch
//
//  Off until a hiker turns it on, from a button on the map's leading edge
//  that is there while a walk is under way (`MapCoordinator+JunctionButton.swift`).
//  A voice, and the location indicator that comes with the feed, are not
//  things to start for a hiker who has not asked. The answer is kept, so a
//  hiker who wants the warnings has them on every walk after, and the watch
//  is told it with the library (``WatchLibraryDigest/junctionWarningsEnabled``).
//
//  ## One observable, read by one leaf
//
//  ``isOn`` and ``isOffered`` change on a tap or a walk starting or ending,
//  and only the map button reads them. Everything that changes per fix is
//  `@ObservationIgnored`: nothing is drawn from it.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import os

@MainActor
@Observable
final class JunctionGuide {
    private static let logger = Logger(subsystem: "OpenHikes", category: "JunctionGuide")

    /// Whether the hiker wants junction warnings.
    private(set) var isOn: Bool
    /// Whether there is a walk for the switch to apply to, which is when the
    /// map offers it.
    private(set) var isOffered = false

    @ObservationIgnored private let walk: TrailWalkSession
    @ObservationIgnored private let graph: (any TrailGraphProviding)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let feed: any JunctionLocationFeeding
    @ObservationIgnored private let voice: any JunctionSpeaking
    /// The walk being guided, while one is.
    @ObservationIgnored private var guided: Guided?

    /// How far from the line a fix parks the feed — see this file's header.
    /// Far past any wrong turn a warning could still help with: the
    /// off-trail question has asked that hiker long before.
    static let parkOffRouteMeters: Double = 1000

    /// What guiding one walk has found out so far.
    private struct Guided {
        let hikeID: UUID
        /// The walked line, once it has been read and its junctions found.
        var profile: RouteProfile?
        var announcer: JunctionAnnouncer?
        /// Where the last fix on the trail matched, which the next is looked
        /// for near: a hiker walks a few metres between fixes.
        var lastDistance: Double?
        var preparation: Task<Void, Never>?
        /// The line or its graph could not be read, or a region of the graph
        /// could not be fetched: tried again when the app next comes to the
        /// front.
        var isOwed = false
        /// The junctions were found on a graph that lacked a region the line
        /// crosses: tried again when the downloads open, keeping what was
        /// found.
        var isPartial = false
        /// Whether the feed is running for this walk.
        var isListening = false
    }

    /// - Parameters:
    ///   - graph: the trail graph the junctions are read from. `nil` finds
    ///     none, and the guide says nothing.
    ///   - feed: where fixes come from — see `JunctionLocationFeed.swift`.
    ///   - voice: what they are said through — see `JunctionVoice.swift`.
    init(
        walk: TrailWalkSession,
        graph: (any TrailGraphProviding)?,
        defaults: UserDefaults,
        feed: any JunctionLocationFeeding,
        voice: any JunctionSpeaking
    ) {
        self.walk = walk
        self.graph = graph
        self.defaults = defaults
        self.feed = feed
        self.voice = voice
        isOn = defaults.object(forKey: SettingsKey.junctionWarningsEnabled) as? Bool
            ?? SettingsDefault.junctionWarningsEnabled
        watchWalk()
    }

    /// The guide this launch gets: the real feed and voice, or, for a launch
    /// that must not reach Core Location or the audio session — a hosted
    /// suite, or a UI test, where a background session would outlive the
    /// test — a guide that keeps its switch, takes no fix and says nothing.
    static func forThisLaunch(
        walk: TrailWalkSession,
        graph: (any TrailGraphProviding)?,
        defaults: UserDefaults
    ) -> JunctionGuide {
        #if os(iOS)
        if !AppLaunchEnvironment.isRunningTests {
            return JunctionGuide(
                walk: walk,
                graph: graph,
                defaults: defaults,
                feed: SystemJunctionLocationFeed(),
                voice: SystemJunctionVoice()
            )
        }
        #endif
        return JunctionGuide(
            walk: walk,
            graph: graph,
            defaults: defaults,
            feed: DormantJunctionLocationFeed(),
            voice: SilentJunctionVoice()
        )
    }

    /// The map button.
    ///
    /// Turning the warnings on says so aloud, which is also the hiker's check
    /// that the volume is up before the first fork.
    func toggle() {
        isOn.toggle()
        defaults.set(isOn, forKey: SettingsKey.junctionWarningsEnabled)
        if isOn { voice.speak(String(localized: "Junction warnings on")) }
        sync()
    }

    /// Whether a walk's junctions have been found and the guide is listening
    /// for the fixes that reach them — for a suite to wait on.
    var isGuiding: Bool { guided?.announcer != nil }

    /// Whether the walk's junctions, or some of them, could not be found for
    /// want of the network, and are asked for again at the next
    /// ``sceneDidBecomeActive()`` — for a suite to wait on.
    var isOwed: Bool { guided?.isOwed == true }

    /// Whether the walk's line and junctions are being read — for a suite to
    /// see that a callback asked for nothing.
    var isReading: Bool { guided?.preparation != nil }

    /// The app came to the front. A feed parked far from the line listens
    /// again, even while the line is being read again: the walk's own feeds
    /// have just had their say on whether it is still a walk, and if the
    /// hiker is still far off, the first fix parks it again. And junctions
    /// that could not be found for want of the network are asked for again.
    func sceneDidBecomeActive() {
        guard let current = guided else { return }
        if !current.isListening, current.announcer?.junctions.isEmpty == false {
            listen()
        }
        if current.isOwed, current.preparation == nil {
            prepare(hikeID: current.hikeID)
        }
    }

    /// The downloaded areas were opened anew: the launch's first opening,
    /// which a walk adopted at launch can start reading its graph before, or
    /// an area that came down during the walk. A walk whose junctions are not
    /// found yet, owed or still being read, or were found on a graph that
    /// lacked part of the line, reads them again, since the graph may be on
    /// the device now; one guided on the whole line keeps what it found.
    func downloadsDidChange() {
        guard let current = guided, current.announcer == nil || current.isPartial else { return }
        current.preparation?.cancel()
        prepare(hikeID: current.hikeID)
    }

    /// The junctions of the walk being guided, once found.
    var junctions: [TrailJunction] { guided?.announcer?.junctions ?? [] }

    private func watchWalk() {
        sync()
        reobserving(self, walk) {
            _ = walk.phase
            _ = walk.walkedHikeID
        } onChange: { guide, _ in
            guide.watchWalk()
        }
    }

    /// Starts guiding the walk under way, stops guiding one that is no
    /// longer following, and moves the button's two flags.
    private func sync() {
        let walkedHikeID = walk.walkedHikeID
        let offered = walkedHikeID != nil
        if isOffered != offered { isOffered = offered }
        guard isOn, walk.phase == .following, let walkedHikeID else {
            stop()
            return
        }
        guard guided?.hikeID != walkedHikeID else { return }
        stop()
        start(hikeID: walkedHikeID)
    }

    private func start(hikeID: UUID) {
        guided = Guided(hikeID: hikeID)
        prepare(hikeID: hikeID)
    }

    /// Reads the walk's line and finds its junctions, off the main actor.
    private func prepare(hikeID: UUID) {
        guided?.isOwed = false
        let earlier = guided?.announcer?.junctions ?? []
        guided?.preparation = Task { [weak self, walk, graph] in
            var read: (line: RouteProfile, found: TrailJunctionFinder.Found)?
            if let line = await walk.lineForJunctions(),
               let found = try? await TrailJunctionFinder.find(along: line, from: graph, keeping: earlier) {
                read = (line, found)
            }
            guard !Task.isCancelled, let self, guided?.hikeID == hikeID else { return }
            guided?.preparation = nil
            guard let read else {
                // A read that failed is not a line without junctions. A walk
                // guided on part of its graph keeps what it found there, and
                // is still partial.
                guided?.isOwed = true
                Self.logger.info("A walk's junctions could not be found; asking again in the foreground")
                return
            }
            prepared(read.line, found: read.found)
        }
    }

    /// The walk's line and junctions, found: from here on its fixes are
    /// matched and its junctions announced, if it has any. Found again over
    /// more of the graph, they replace those found before, less those kept
    /// where the new read could not reach, and what has been said stays said.
    private func prepared(_ line: RouteProfile, found: TrailJunctionFinder.Found) {
        let before = guided?.announcer
        guided?.profile = line
        guided?.announcer = before?.replacingJunctions(with: found.junctions)
            ?? JunctionAnnouncer(junctions: found.junctions, direction: walk.travelDirection)
        guided?.isPartial = found.isPartial
        guided?.isOwed = found.awaitsNetwork
        Self.logger.info(
            "Guiding a walk past \(found.junctions.count, privacy: .public) junctions; partial: \(found.isPartial)"
        )
        if found.junctions.isEmpty {
            // Read again with nothing left to say: no feed for it.
            if guided?.isListening == true {
                guided?.isListening = false
                feed.stop()
            }
        } else if before?.junctions.isEmpty != false {
            // A walk that had junctions is listening already, or parked far
            // from the line until the app comes back, and stays so.
            listen()
        }
    }

    private func listen() {
        guided?.isListening = true
        feed.start { [weak self] fix in self?.receive(fix) }
    }

    /// Stops the feed for a hiker far from the line, until the app comes back
    /// — see this file's header.
    private func park() {
        guided?.isListening = false
        guided?.lastDistance = nil
        guided?.announcer?.forgetPosition()
        feed.stop()
        Self.logger.info("Parked junction warnings: the hiker is far from the line")
    }

    private func stop() {
        guard let current = guided else { return }
        current.preparation?.cancel()
        guided = nil
        feed.stop()
        voice.stopSpeaking()
    }

    private func receive(_ fix: JunctionFix) {
        guard var current = guided, let profile = current.profile, var announcer = current.announcer else { return }
        // Continuity alone once there is a match. On the way back down an
        // out-and-back it may put the hiker on the outbound leg, walking it
        // backwards, and the advice for that is the same advice: a junction
        // carries what to do walking either way.
        guard let match = profile.nearestPoint(to: fix.coordinate, near: current.lastDistance, heading: fix.course)
        else { return }
        guard match.offRouteMeters <= Self.parkOffRouteMeters else {
            park()
            return
        }
        let onTrail = match.offRouteMeters <= RouteProfile.followMatchThresholdMeters
        if onTrail { current.lastDistance = match.distanceAlongRoute }
        let cue = announcer.advance(to: match.distanceAlongRoute, isOnTrail: onTrail)
        current.announcer = announcer
        guided = current
        if let cue { voice.speak(cue.sentence) }
    }
}
