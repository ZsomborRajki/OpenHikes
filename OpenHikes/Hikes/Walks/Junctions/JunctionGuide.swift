//
//  JunctionGuide.swift
//  OpenHikes
//
//  Junction warnings: a voice, before each fork on the trail being followed,
//  saying which way the trail goes.
//
//  - It runs only with the switch on, a walk *following* and junctions on the
//    line. Then it takes a feed of its own: see `JunctionLocationFeed.swift`.
//  - A line or a graph that could not be read is owed, and asked for again
//    when the app comes to the front or the downloaded areas open.
//  - A graph read with a region missing is partly owed. What it holds is
//    said, and the line is read again until a read covers it all, keeping
//    what was said and what was found on ground the new read could not reach.
//  - Far from the line the feed is parked until the app comes to the front:
//    most often the hiker has driven home with the walk still following.
//
//  ``isOn`` and ``isOffered`` are read by the map button. What changes per
//  fix is `@ObservationIgnored`.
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

    private(set) var isOn: Bool
    /// Read the walk directly so the map knows the button is leaving even
    /// when the activity capsule's observation fires before this guide's.
    var isOffered: Bool { walk.walkedHikeID != nil }

    @ObservationIgnored private let walk: TrailWalkSession
    @ObservationIgnored private let graph: (any TrailGraphProviding)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let feed: any JunctionLocationFeeding
    @ObservationIgnored private let voice: any JunctionSpeaking
    @ObservationIgnored private var guided: Guided?

    /// How far from the line a fix parks the feed: far past any wrong turn a
    /// warning could still help with.
    static let parkOffRouteMeters: Double = 1000

    private struct Guided {
        let identity: WalkIdentity
        var hikeID: UUID { identity.hikeID }
        var profile: RouteProfile?
        var announcer: JunctionAnnouncer?
        /// Where the last fix on the trail matched, which the next is looked
        /// for near.
        var lastDistance: Double?
        var preparation: Task<Void, Never>?
        /// The line or its graph could not be read, or a region could not be
        /// fetched: tried again when the app comes to the front.
        var isOwed = false
        /// The junctions were found on a graph that lacked a region the line
        /// crosses: tried again when the downloads open.
        var isPartial = false
        var isListening = false
    }

    /// - Parameter graph: `nil` finds no junctions, and the guide says nothing.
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
        isOn = defaults.isOn(.junctionWarnings)
        watchWalk()
    }

    /// The guide this launch gets. A test launch must not reach Core Location
    /// or the audio session: a background session would outlive the test.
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

    /// The map button. Turning the warnings on says so aloud, which is also the
    /// hiker's check that the volume is up.
    func toggle() {
        isOn.toggle()
        defaults.set(isOn, forKey: SettingsSwitch.junctionWarnings.key)
        if isOn { voice.speak(String(localized: "Junction warnings on")) }
        sync()
    }

    /// For a suite to wait on.
    var isGuiding: Bool { guided?.announcer != nil }

    /// For a suite to wait on.
    var isOwed: Bool { guided?.isOwed == true }

    /// For a suite to see that a callback asked for nothing.
    var isReading: Bool { guided?.preparation != nil }

    /// The app came to the front: a parked feed listens again, and what is owed
    /// is asked for again. If the hiker is still far off, the first fix parks
    /// it again.
    func sceneDidBecomeActive() {
        guard let current = guided else { return }
        if !current.isListening, current.announcer?.junctions.isEmpty == false {
            listen()
        }
        if current.isOwed, current.preparation == nil {
            prepare(hikeID: current.hikeID)
        }
    }

    /// The downloaded areas were opened anew. A walk adopted at launch can
    /// start reading its graph before they are.
    func downloadsDidChange() {
        guard let current = guided, current.announcer == nil || current.isPartial else { return }
        current.preparation?.cancel()
        prepare(hikeID: current.hikeID)
    }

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

    /// Starts guiding the walk under way, or stops guiding one that is no
    /// longer following.
    private func sync() {
        guard isOn, walk.phase == .following, let identity = walk.walkIdentity else {
            stop()
            return
        }
        guard guided?.identity != identity else { return }
        stop()
        guided = Guided(identity: identity)
        prepare(hikeID: identity.hikeID)
    }

    private func prepare(hikeID: UUID) {
        guided?.isOwed = false
        let earlier = guided?.announcer?.junctions ?? []
        guided?.preparation = Task { [weak self, walk, graph] in
            var read: (line: RouteProfile, found: TrailJunctionFinder.Found)?
            if case let .along(line) = await walk.carriedLine(),
               let found = try? await TrailJunctionFinder.find(along: line, from: graph, keeping: earlier) {
                read = (line, found)
            }
            guard !Task.isCancelled, let self, guided?.hikeID == hikeID else { return }
            guided?.preparation = nil
            guard let read else {
                // Not a line without junctions. What an earlier read found is
                // kept.
                guided?.isOwed = true
                Self.logger.info("A walk's junctions could not be found; asking again in the foreground")
                return
            }
            prepared(read.line, found: read.found)
        }
    }

    /// Found again over more of the graph, the junctions replace those found
    /// before, and what has been said stays said.
    private func prepared(_ line: RouteProfile, found: TrailJunctionFinder.Found) {
        let before = guided?.announcer
        guided?.profile = line
        guided?.announcer = before?.replacingJunctions(with: found.junctions)
            ?? JunctionAnnouncer(junctions: found.junctions, direction: walk.record?.coverage.direction)
        guided?.isPartial = found.isPartial
        guided?.isOwed = found.awaitsNetwork
        Self.logger.info(
            "Guiding a walk past \(found.junctions.count, privacy: .public) junctions; partial: \(found.isPartial)"
        )
        if found.junctions.isEmpty {
            // Read again with nothing left to say.
            if guided?.isListening == true {
                guided?.isListening = false
                feed.stop()
            }
        } else if before?.junctions.isEmpty != false {
            // A walk that had junctions is listening already, or parked, and
            // stays so.
            listen()
        }
    }

    private func listen() {
        guided?.isListening = true
        feed.start { [weak self] fix in self?.receive(fix) }
    }

    /// Stops the feed for a hiker far from the line, until the app comes back.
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

    private func receive(_ fix: CLLocation) {
        guard var current = guided, current.isListening, current.identity == walk.walkIdentity,
              walk.phase == .following, let profile = current.profile, var announcer = current.announcer
        else { return }
        // Continuity alone once there is a match. It may put a hiker on the way
        // back on the outbound leg, and a junction's advice is the same.
        guard let match = profile.nearestPoint(
            to: fix.coordinate, near: current.lastDistance, heading: LocationFixPolicy.course(of: fix)
        ) else { return }
        let parks = match.offRouteMeters > Self.parkOffRouteMeters
        let onTrail = match.offRouteMeters <= RouteProfile.followMatchThresholdMeters
        // The walk matches for itself, heading first. The last fix before parking
        // may be the one that earns an off-trail warning.
        walk.tracker?.handleBackgroundFix(fix, from: .junction(current.identity)) {
            parks || couldFinish(near: fix, on: profile, matchedAt: onTrail ? match.distanceAlongRoute : nil)
        }
        guard walk.walkIdentity == current.identity else { return }
        if parks {
            park()
            return
        }
        if onTrail { current.lastDistance = match.distanceAlongRoute }
        let cue = announcer.advance(to: match.distanceAlongRoute, isOnTrail: onTrail)
        current.announcer = announcer
        guided = current
        if let cue { voice.speak(cue.sentence) }
    }

    /// A break between GPX segments adds no walking distance. The last
    /// fifty meters can be far from the final coordinate. Conversely, on an
    /// out-and-back the announcer can still see the outbound leg at the
    /// finish. Only the walk's heading-first match can actually finish it.
    private func couldFinish(near fix: CLLocation, on profile: RouteProfile, matchedAt distance: Double?) -> Bool {
        guard let record = walk.record, let first = profile.coordinates.first, let last = profile.coordinates.last
        else { return false }
        func reachesEnd(at distance: Double) -> Bool {
            var projected = record
            projected.coverage.record(distance: distance, accuracy: fix.horizontalAccuracy)
            return projected.reachesEnd(atMatch: distance)
        }
        let proximity = TrailWalkPolicy.reachedEndProximityMeters
        let length = record.routeDistanceMeters
        if let distance, min(distance, length - distance) <= proximity, reachesEnd(at: distance) { return true }

        // Allow for a fix to one side of the trail. Away from the ends
        // there is no need to project coverage.
        let reach = proximity + RouteProfile.followMatchThresholdMeters
        return (RouteGeometry.distanceMeters(from: fix.coordinate, to: first) <= reach && reachesEnd(at: 0))
            || (RouteGeometry.distanceMeters(from: fix.coordinate, to: last) <= reach && reachesEnd(at: length))
    }
}
