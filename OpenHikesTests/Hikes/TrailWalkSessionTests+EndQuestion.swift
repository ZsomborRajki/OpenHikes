//
//  TrailWalkSessionTests+EndQuestion.swift
//  OpenHikesTests
//
//  ``WalkEndQuestion`` read off a real walk: what an End comes to, what a walk
//  that finishes its trail by itself does, and the Pause and Resume that share
//  End's two places.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension TrailWalkSessionTests {
    @Test("End asks nothing when there is no walk to end")
    func endQuestionNeedsAWalk() {
        let question = WalkEndQuestion(session: session(), endings: EventFeed())

        question.ask()

        #expect(!question.isAsking)
    }

    /// Whole strings: a limit rounded as a distance is, to 100 yd, promises to
    /// keep a walk of 105 yd, which goes.
    @Test("End says the shortest hike it keeps in the region's units", arguments: [
        ("en_US", "328 ft"), ("en_GB", "109 yd"), ("en_DE", "100 m"),
    ])
    func endQuestionNamesTheShortestHikeKept(region: String, shortest: String) {
        let message = WalkEndQuestion.message(locale: Locale(identifier: region))

        #expect(message.hasSuffix("A hike under \(shortest) is not."), "\(message)")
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

    /// One step short of the end, the walk has covered the trail without
    /// reaching it, and only *End and Save Hike* finishes it there. *End Hike
    /// and Record* calls the session's End directly. The prompt is wired as
    /// ``OpenHikesModel`` wires it.
    @Test("End and Save Hike asks for a rating once the walk covered its trail, and the record button's End does not")
    func endQuestionAsksForARatingAtTheTrailsEnd() throws {
        let session = session()
        var prompts = 0
        let review = AppReviewPrompt {
            prompts += 1
            return true
        }
        let question = OpenHikesModel.makeWalkEnd(walks: session, endings: EventFeed(), review: review)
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

    /// What ``WalkEndQuestion`` did, wired to a session as ``OpenHikesModel``
    /// wires it.
    private final class Told {
        let question: WalkEndQuestion
        private let endings = EventFeed<ActivityEnding>()
        private let sent: FeedReader<ActivityEnding>
        private let log = Log()

        private final class Log {
            var felt: [HapticMoment] = []
            var prompts = 0
        }

        var felt: [HapticMoment] { log.felt }
        var prompts: Int { log.prompts }

        init(_ session: TrailWalkSession) {
            let review = AppReviewPrompt { [log] in
                log.prompts += 1
                return true
            }
            question = OpenHikesModel.makeWalkEnd(walks: session, endings: endings, review: review) { [log] moment in
                log.felt.append(moment)
            }
            sent = FeedReader(endings.events())
        }

        /// Everything sent so far, read once a marker sent now has arrived.
        func endingsSent() async -> [ActivityEnding] {
            let marker = ActivityEnding.recordingDiscarded(hikeID: UUID())
            endings.send(marker)
            await settleDelegateHop(until: "the marker to be read") { [sent] in sent.received.last == marker }
            return sent.received.filter { if case .recordingDiscarded = $0 { false } else { true } }
        }
    }

    @Test("a walk that finishes its trail is felt, sent and asked about once, and an End as before")
    func finishedTrailIsTold() async throws {
        let session = session()
        let told = Told(session)
        let hike = hike()
        let profile = RouteProfile(route: hike.route)

        walk(session, hike: hike, profile: profile, from: 0, through: profile.coordinates.count - 1)
        let finished = try #require(try walks(of: hike).first)
        #expect(finished.endReason == .reachedEnd, "precondition: nobody tapped End")
        #expect(await told.endingsSent() == [.trailFinished(hikeID: hike.id, walkID: finished.id)])
        #expect(told.felt == [.walkSaved])
        #expect(told.prompts == 1)

        session.recordOffRoute(hikeID: hike.id)
        walk(session, hike: hike, profile: profile, from: 0, through: 5)
        told.question.ask()
        told.question.end()
        let ended = try #require(try walks(of: hike).first { $0.id != finished.id })
        #expect(await told.endingsSent().last == .walkKept(hikeID: hike.id, walkID: ended.id))
        #expect(await told.endingsSent().count == 2)
        #expect(told.felt == [.walkSaved, .walkSaved])
    }

    @Test(
        "a walk that ended any other way by itself is neither felt nor sent",
        arguments: [TrailWalkEndReason.abandoned, .ended, .recorded, .routeChanged]
    )
    func otherEndsAreNotTold(reason: TrailWalkEndReason) async {
        let told = Told(session())

        told.question.walkWasKept(Fixture.walk(of: hike(), endReason: reason))

        #expect(await told.endingsSent().isEmpty)
        #expect(told.felt.isEmpty)
    }

    /// The question stays up, because nothing takes it back, and its End can
    /// still be tapped.
    @Test("a walk that finishes under its End question opens its summary from the answer alone")
    func finishedUnderTheQuestion() async throws {
        let session = session()
        let told = Told(session)
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        let last = profile.coordinates.count - 1
        walk(session, hike: hike, profile: profile, from: 0, through: last - 1)
        told.question.ask()

        walk(session, hike: hike, profile: profile, from: last, through: last)
        #expect(session.walkedHikeID == nil, "precondition: the fix ended it")
        #expect(await told.endingsSent().isEmpty, "the question is still up")
        #expect(told.felt == [.walkSaved])

        told.question.end()
        told.question.end()

        let kept = try #require(try walks(of: hike).first)
        #expect(await told.endingsSent() == [.walkKept(hikeID: hike.id, walkID: kept.id)])
        #expect(told.felt == [.walkSaved], "felt as it finished, and not again")
        #expect(told.prompts == 1)
    }

    @Test("a walk that finishes under its End question is told as finished when the answer is Cancel")
    func cancelledUnderAFinishedWalk() async throws {
        let session = session()
        let told = Told(session)
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        let last = profile.coordinates.count - 1
        walk(session, hike: hike, profile: profile, from: 0, through: last - 1)
        told.question.ask()
        told.question.keepWalking()
        #expect(session.walkedHikeID == hike.id)
        #expect(await told.endingsSent().isEmpty, "nothing has ended yet")

        told.question.ask()
        walk(session, hike: hike, profile: profile, from: last, through: last)
        #expect(session.walkedHikeID == nil, "precondition: the fix ended it")
        told.question.keepWalking()
        told.question.keepWalking()

        let kept = try #require(try walks(of: hike).first)
        #expect(await told.endingsSent() == [.trailFinished(hikeID: hike.id, walkID: kept.id)])
        #expect(told.felt == [.walkSaved], "felt as it finished, and not again")
        #expect(told.prompts == 1)
    }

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
        // A marker sent after `end()` returns arrives after anything `end()`
        // sent, so a reader holding the marker alone proves that nothing was.
        let marker = ActivityEnding.recordingDiscarded(hikeID: nil)
        endings.send(marker)
        await settleDelegateHop(until: "the marker to be read") { !sent.received.isEmpty }

        #expect(session.walkedHikeID == nil)
        #expect(sent.received == [marker], "a dropped walk sends nothing ahead of the marker")
        #expect(!question.isRefused)
    }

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
