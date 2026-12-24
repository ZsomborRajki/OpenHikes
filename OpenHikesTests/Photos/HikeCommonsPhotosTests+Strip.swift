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
        private let line = ShownLine()

        init(asking commons: HikeCommonsStub) throws {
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
