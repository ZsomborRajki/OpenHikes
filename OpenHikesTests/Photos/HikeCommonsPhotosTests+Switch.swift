//
//  HikeCommonsPhotosTests+Switch.swift
//  OpenHikesTests
//
//  *Add Photos from Wikimedia Commons* turned off: nothing is asked, a
//  question already out keeps nothing, and the hike stays owed for when the
//  switch is turned on again — see `SettingsSwitch.commonsPhotos`.
//

import Foundation
import Observation
@testable import OpenHikes
import OpenHikesData
import Testing

/// The hiker's switch, as the Photos settings page writes it, and as
/// observable as ``StoredSettings`` makes it. At file scope, because the
/// macro's conformance cannot reach a type private to an extension.
@MainActor
@Observable
private final class Switch {
    var isOn: Bool

    init(isOn: Bool) {
        self.isOn = isOn
    }
}

extension HikeCommonsPhotosTests {
    @Test("with the switch off, Commons is asked nothing and the hike stays owed")
    func switchedOffAsksNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2))
        let photos = HikeCommonsOpening().photos(asking: commons)

        #expect(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) { false } == nil)

        #expect(commons.calls == 0)
        #expect(!photos.isSearching)
        #expect(!hike.commonsPhotosAsked)
    }

    @Test("turning the switch off while Commons is asked keeps nothing it finds, and writes no answer")
    func switchedOffMidQuestionKeepsNothing() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2), hold: .beforeAnswering)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)
        let toggle = Switch(isOn: true)

        let question = try #require(
            photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) { toggle.isOn }
        )
        await settleDelegateHop(until: "the question was asked") { commons.calls == 1 }
        toggle.isOn = false
        commons.release()
        await question.value

        #expect(hike.photos.isEmpty)
        #expect(!hike.commonsPhotosAsked, "turned on again, the next opening asks")
    }

    /// The photo section can be covered, by *Places Around Trail* say, as the
    /// switch is turned off on another device. The question hears of it itself.
    @Test("the switch turned off with nothing on screen to hear it withdraws the question")
    func switchedOffUnseenWithdraws() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2), hold: .beforeAnswering)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)
        let toggle = Switch(isOn: true)

        let question = try #require(
            photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) { toggle.isOn }
        )
        await settleDelegateHop(until: "the question was asked") { commons.calls == 1 }
        toggle.isOn = false
        await settleDelegateHop(until: "the question withdrew itself") { !photos.isSearching }
        // Released whatever happened, so a question that went on asking
        // fails here rather than holding the suite.
        commons.release()
        await question.value

        #expect(question.isCancelled)
        #expect(hike.photos.isEmpty)
        #expect(!hike.commonsPhotosAsked)
    }

    @Test("the switch turned off and on again under a question asks no more in this opening")
    func withdrawnQuestionIsNotAskedAgain() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let commons = HikeCommonsStub(.photos(2), hold: .beforeAnswering)
        let opening = HikeCommonsOpening()
        let photos = opening.photos(asking: commons)
        let toggle = Switch(isOn: true)

        let question = try #require(
            photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) { toggle.isOn }
        )
        await settleDelegateHop(until: "the question was asked") { commons.calls == 1 }
        toggle.isOn = false
        await settleDelegateHop(until: "the question withdrew itself") { !photos.isSearching }
        commons.release()
        await question.value
        toggle.isOn = true

        #expect(hike.photos.isEmpty)
        #expect(!hike.commonsPhotosAsked)
        #expect(photos.searchIfOwed(hike, along: HikeCommonsOpening.line(of: hike)) { toggle.isOn } == nil)
        #expect(commons.calls == 1)
    }
}
