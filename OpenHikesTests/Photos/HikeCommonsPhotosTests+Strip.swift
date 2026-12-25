//
//  HikeCommonsPhotosTests+Strip.swift
//  OpenHikesTests
//
//  What the photo strip of a hike's screen hands the question: the line that
//  has landed, each time it changes, and the hiker's switch.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

extension HikeCommonsPhotosTests {
    /// A saved hike's strip in a window, over a line that follows the hike.
    @MainActor
    private final class HostedStrip {
        let hike: Hike
        let photos: HikeCommonsPhotos
        let defaults = Scratch.defaults()
        let window: HostedWindow
        private let container: ModelContainer
        private let opening = HikeCommonsOpening()
        private let selection = ShownLineTests.selection()
        let line: ShownLine

        /// Nothing follows the selection, so the line is read through `fetch`.
        init(asking commons: HikeCommonsStub, reading fetch: FailingLineFetch = FailingLineFetch(failing: [])) throws {
            line = ShownLine(fetch: fetch.fetch)
            container = try Scratch.container()
            hike = Fixture.hike(in: container.mainContext)
            try container.mainContext.save()
            photos = opening.photos(asking: commons)
            line.show(hike, selection: selection.lines, followedBy: selection.watch)
            window = try HostedWindow(HikePhotoSection(
                hike: hike,
                line: line,
                discovery: PhotoDiscoverySession(),
                commons: photos,
                settings: StoredSettings(defaults: defaults),
                store: opening.sandbox.store,
                onOpen: { _ in /* no-op */ }
            ))
        }

        /// Asks for a line that is owed once more, as a pushed screen does.
        func showLine() {
            line.show(hike, selection: selection.lines, followedBy: selection.watch)
        }

        func redrawLine() throws {
            hike.replaceRoute(with: ShownLineTests.movedRoute)
            try container.mainContext.save()
        }
    }

    @Test("a new line on screen withdraws the strip's question about the old one, and is asked about")
    func stripAsksAboutANewLine() async throws {
        let commons = HikeCommonsStub(.photos(2), hold: .beforeAnswering)
        let strip = try HostedStrip(asking: commons)
        defer { strip.window.dismiss() }
        await strip.window.settle(until: "the first line was asked about") { commons.calls == 1 }
        let first = try #require(strip.photos.task)

        try strip.redrawLine()
        await strip.window.settle(until: "the new line was asked about") { commons.calls == 2 }
        #expect(first.isCancelled)
        // Released whatever happened, so a question that went on asking fails
        // here rather than holding the suite.
        commons.release()
        await first.value
        await strip.window.settle(until: "the new line was answered") { !strip.photos.isSearching }

        #expect(strip.hike.photos.count == 2)
        #expect(strip.hike.photos.allSatisfy { photo in
            photo.license?.sourceURL.lastPathComponent.hasPrefix("File:2-") == true
        })
    }

    /// The question sends where the line runs, and an edit can have cut some of
    /// it off.
    @Test("an edited line that cannot be read withdraws the question about the old one, and is asked about once read")
    func stripAsksNothingAboutAnOwedLine() async throws {
        let commons = HikeCommonsStub(.photos(2), hold: .beforeAnswering)
        let fetch = FailingLineFetch(failing: [])
        let strip = try HostedStrip(asking: commons, reading: fetch)
        defer { strip.window.dismiss() }
        await strip.window.settle(until: "the first line was asked about") { commons.calls == 1 }
        let first = try #require(strip.photos.task)

        fetch.fail(true)
        try strip.redrawLine()
        await strip.window.settle(until: "the question was withdrawn") {
            strip.line.isOwed && !strip.photos.isSearching
        }
        #expect(first.isCancelled)
        #expect(commons.calls == 1)

        fetch.fail(false)
        strip.showLine()
        await strip.window.settle(until: "the edited line was asked about") { commons.calls == 2 }
        #expect(strip.line.current?.route == ShownLineTests.movedRoute)
        commons.release()
        await first.value
        await strip.window.settle(until: "the edited line was answered") { !strip.photos.isSearching }
    }

    @Test("the switch turned off withdraws the strip's question, and nothing it finds is kept")
    func stripHearsTheSwitch() async throws {
        let commons = HikeCommonsStub(.photos(2), hold: .beforeAnswering)
        let strip = try HostedStrip(asking: commons)
        defer { strip.window.dismiss() }
        await strip.window.settle(until: "the line was asked about") { commons.calls == 1 }
        let question = try #require(strip.photos.task)

        strip.defaults.set(false, forKey: SettingsSwitch.commonsPhotos.key)
        await strip.window.settle(until: "the question was withdrawn") { !strip.photos.isSearching }
        #expect(question.isCancelled)
        commons.release()
        await question.value

        #expect(strip.hike.photos.isEmpty)
        #expect(!strip.hike.commonsPhotosAsked)
        #expect(commons.calls == 1)
    }
}
