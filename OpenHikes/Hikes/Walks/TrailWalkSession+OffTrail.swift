//
//  TrailWalkSession+OffTrail.swift
//  OpenHikes
//
//  A hiker who has left the trail they are walking is asked what they mean by
//  it: go on following the trail, or record their own hike instead.
//
//  ``MovementReminderController`` decides when to ask, with the *Off the
//  trail* banner. The question stands until it is answered, the hiker is back
//  on the trail, or the walk is paused or over. It is asked once more when
//  *Record Instead* could not be done, because nothing else would ask about a
//  departure already asked about.
//
//  *Record Instead* ends the walk where it last matched, not at the tap,
//  which can be hours later. The walk goes on while its points are built, so
//  the points and the row are made from one state of it, with nothing between
//  the last look and the end. A line that could not be read ends nothing, and
//  neither does an end the store refused.
//

import Foundation
import OpenHikesData

struct OffTrailQuestion: Equatable {
    let hikeID: UUID
    /// The trail's name when the question was raised, so the alert reads
    /// nothing of the hike.
    let trailTitle: String
    /// Whether this is asked again because *Record Instead* could not be done.
    var handOffFailed = false
}

/// What handing the walk under way to a recording came to.
enum WalkHandOff {
    /// The walk is over, as the ``TrailWalkEnd`` says. `seed` is what the
    /// recording begins with, `nil` when there was nothing to carry.
    case ended(TrailWalkEnd, seed: RecordingSeed?)
    /// There was no walk to hand over, or it ended on its own while its line
    /// was read. A recording begins with nothing.
    case noWalk
    /// Another walk took this one's place meanwhile, and nothing may record
    /// beside it. Nothing is said: the question was about a walk that is over.
    case overtaken
    /// The walk is still under way: its line could not be read, or the store
    /// refused the end. Its question is asked again.
    case refused
}

/// The line a walk is along, read for what it covered to be carried on.
nonisolated enum CarriedLine: Sendable {
    case along(RouteProfile)
    /// The row is gone, or its line is no longer the one the walk is along.
    case nothing
    /// The fetch failed, which says nothing about the line.
    case unreadable
}

extension TrailWalkSession {
    func listenForOffTrailQuestion() {
        reminders?.offTrailQuestionDidChange = { [weak self] isAsked in
            if isAsked {
                self?.askAboutLeavingTrail()
            } else {
                self?.withdrawOffTrailQuestion()
            }
        }
    }

    /// Asks only of a walk that is following: a paused walk's hiker is
    /// somewhere else on purpose.
    func askAboutLeavingTrail() {
        guard let record, record.phase == .following, let walkedHike else { return }
        Self.refresh(walkedHike)
        offTrailQuestion = OffTrailQuestion(hikeID: record.hikeID, trailTitle: walkedHikeTitle)
    }

    /// Takes the question back. This departure is not asked about again.
    func withdrawOffTrailQuestion() {
        offTrailQuestion = nil
    }
}

// MARK: - Recording instead

extension TrailWalkSession {
    /// Ends the walk under way for a recording that takes over from it. The
    /// walk is looked at again after every suspension, because it goes on
    /// through them.
    func handOffToRecording() async -> WalkHandOff {
        guard let asked = record else { return .noWalk }
        let line = await carriedLine()
        var walk = asked
        var seed: RecordingSeed?
        repeat {
            guard let current = record else { return .noWalk }
            guard current.hikeID == asked.hikeID, current.startedAt == asked.startedAt else { return .overtaken }
            walk = current
            switch line {
            case .unreadable:
                askAgainAfterFailedHandOff()
                return .refused
            case .nothing: seed = nil
            case let .along(profile): seed = await Self.seed(carrying: walk, along: profile)
            }
        } while record != walk
        // Nothing between the look above and the end: the points and the row
        // describe one walk.
        let end = finish(reason: .ended, at: min(walk.lastActivityAt, clock()))
        if case .refused = end {
            askAgainAfterFailedHandOff()
            return .refused
        }
        return .ended(end, seed: seed)
    }

    private func askAgainAfterFailedHandOff() {
        guard let record else { return }
        offTrailQuestion = OffTrailQuestion(hikeID: record.hikeID, trailTitle: walkedHikeTitle, handOffFailed: true)
    }

    /// The profile in hand, or the line read off the main actor for a walk
    /// adopted at launch that its hike's screen has not fed yet.
    func carriedLine() async -> CarriedLine {
        guard let record, let walkedHike, walkedHike.isAttached else { return .nothing }
        if let walkedProfile { return .along(walkedProfile) }
        let read = SelectedLine(fetch: lineLooks.fetch).read(of: walkedHike)
        return await Self.line(of: read, along: record)
    }

    @concurrent
    nonisolated private static func line(of read: SelectedLine.Read, along walk: TrailWalkRecord) async -> CarriedLine {
        if await read.failed { return .unreadable }
        let route = await read.route
        guard !route.isEmpty, walk.isAlong(route) else { return .nothing }
        return .along(RouteProfile(route: route))
    }

    /// Off the main actor, because it walks the line.
    @concurrent
    nonisolated private static func seed(
        carrying walk: TrailWalkRecord,
        along profile: RouteProfile
    ) async -> RecordingSeed? {
        RecordingSeed.carrying(walk, along: profile)
    }
}
