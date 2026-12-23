//
//  TrailWalkSessionTests+EndQuestion.swift
//  OpenHikesTests
//
//  The question End asks, from the walked trail's bar or from the map's
//  capsule, read off a real walk: it asks only while there is a walk, a walk
//  it keeps goes out to open its summary, and the Pause and Resume both places
//  share move the walk, or say that the store refused. See ``WalkEndQuestion``.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension TrailWalkSessionTests {
    @Test("End asks nothing when there is no walk to end")
    func endQuestionNeedsAWalk() {
        let question = WalkEndQuestion(session: session(), endings: EventFeed())

        question.ask()

        #expect(!question.isAsking)
    }

    @Test("a walk End keeps goes out with its trail and its record")
    func endQuestionSendsTheKeptWalk() async throws {
        let session = session()
        let endings = EventFeed<ActivityEnding>()
        let sent = FeedReader(endings.events())
        let question = WalkEndQuestion(session: session, endings: endings)
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        walk(session, hike: hike, profile: profile, from: 0, through: 5)

        question.ask()
        #expect(question.isAsking)
        question.end()

        await settleDelegateHop(until: "the kept walk to be sent") { !sent.received.isEmpty }
        let kept = try #require(try walks(of: hike).first)
        #expect(sent.received == [.walkKept(hikeID: hike.id, walkID: kept.id)])
        #expect(session.walkedHikeID == nil)
        #expect(!question.isRefused)
    }

    /// The rating prompt is wired as ``OpenHikesModel`` wires it. A walk one
    /// step short of the end has covered the trail without reaching it, and
    /// only *End and Save Hike* finishes it there: *End Hike and Record*
    /// calls the session's End directly, for a recording that is starting.
    @Test("End and Save Hike asks for a rating once the walk covered its trail, and the record button's End does not")
    func endQuestionAsksForARatingAtTheTrailsEnd() throws {
        let session = session()
        var prompts = 0
        let review = AppReviewPrompt {
            prompts += 1
            return true
        }
        session.walkWasKept = { review.walkWasKept($0) }
        let question = WalkEndQuestion(session: session, endings: EventFeed(), review: review)
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        let shortOfTheEnd = profile.coordinates.count - 2

        walk(session, hike: hike, profile: profile, from: 0, through: 5)
        question.ask()
        question.end()
        #expect(try walks(of: hike).count == 1)
        #expect(prompts == 0, "a walk ended partway is no finish")

        session.recordOffRoute(hikeID: hike.id)
        walk(session, hike: hike, profile: profile, from: 0, through: shortOfTheEnd)
        #expect(session.walkedHikeID == hike.id, "precondition: covered, but not at the end")
        session.end()
        #expect(try walks(of: hike).count == 2)
        #expect(prompts == 0, "an End for a recording is no finish")

        session.recordOffRoute(hikeID: hike.id)
        walk(session, hike: hike, profile: profile, from: 0, through: shortOfTheEnd)
        question.ask()
        question.end()
        #expect(try walks(of: hike).count == 3)
        #expect(prompts == 1)
    }

    /// Too short to keep is an end all the same, with nothing to open and
    /// nothing to apologise for.
    @Test("a walk too short to keep ends without a summary or a refusal")
    func endQuestionDropsAShortWalk() async {
        let session = session()
        let endings = EventFeed<ActivityEnding>()
        let sent = FeedReader(endings.events())
        let question = WalkEndQuestion(session: session, endings: endings)
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        session.start(hike: hike, profile: profile)
        session.recordForegroundMatch(hike: hike, profile: profile, distance: profile.distances[0])

        question.ask()
        question.end()
        // Nothing is sent for a dropped walk. A marker sent after `end()`
        // returns arrives after anything `end()` sent, so the reader holding
        // the marker alone is the proof.
        let marker = ActivityEnding.recordingDiscarded(hikeID: nil)
        endings.send(marker)
        await settleDelegateHop(until: "the marker to be read") { !sent.received.isEmpty }

        #expect(session.walkedHikeID == nil)
        #expect(sent.received == [marker], "a dropped walk sends nothing ahead of the marker")
        #expect(!question.isRefused)
    }

    /// The capsule asks on another hike's screen, and a fix can end the walk
    /// it asked about and start one along the trail on screen while the
    /// alert is up. The answer was for the first, and the second goes on.
    @Test("End given for a walk that has since ended leaves the next one alone")
    func endQuestionDropsAStaleAnswer() {
        let session = session()
        let question = WalkEndQuestion(session: session, endings: EventFeed())
        let first = hike(title: "Ridge Loop")
        let second = hike(title: "Valley Walk")
        let firstProfile = RouteProfile(route: first.route)
        let secondProfile = RouteProfile(route: second.route)
        walk(session, hike: first, profile: firstProfile, from: 0, through: 3)
        question.ask()

        session.end()
        session.start(hike: second, profile: secondProfile)

        question.end()
        #expect(session.walkedHikeID == second.id, "the first walk's End must not end the second")
        #expect(session.phase == .following)
    }

    @Test("Pause and Resume move the walk")
    func endQuestionTogglesThePhase() {
        let session = session()
        let question = WalkEndQuestion(session: session, endings: EventFeed())
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        walk(session, hike: hike, profile: profile, from: 0, through: 3)

        question.togglePhase()
        #expect(session.phase == .paused)
        question.togglePhase()
        #expect(session.phase == .following)
        #expect(question.refusedPhase == nil)
    }

    /// The alert reads the phase held here, so a refusal nobody held would be
    /// a button that does nothing.
    @Test("a Pause or a Resume the store refused is held for its alert, and the next one that is kept is not")
    func endQuestionHoldsARefusedPhase() {
        var refusing = false
        let session = TrailWalkSession(
            context: context,
            clock: clock.read,
            save: { store in
                if refusing { throw CocoaError(.fileWriteUnknown) }
                try store.save()
            }
        )
        let question = WalkEndQuestion(session: session, endings: EventFeed())
        let hike = hike()
        walk(session, hike: hike, profile: RouteProfile(route: hike.route), from: 0, through: 3)

        refusing = true
        question.togglePhase()
        #expect(question.refusedPhase == .paused)
        #expect(session.phase == .following)

        refusing = false
        question.togglePhase()
        #expect(question.refusedPhase == nil)
        #expect(session.phase == .paused)

        refusing = true
        question.togglePhase()
        #expect(question.refusedPhase == .following)
        #expect(session.phase == .paused)
    }
}
