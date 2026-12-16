//
//  PhotoGalleryTests.swift
//  OpenHikesTests
//
//  What the screens below a full-screen gallery know of it, and ask of it: how
//  it opens, which photograph it is on, and the three ways it goes — see
//  ``PhotoGallery``. The stage is a stand-in that writes down what it was told,
//  so nothing here puts a window up; ``PhotoGalleryStageTests`` does.
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing

@MainActor
@Suite("Photo gallery")
struct PhotoGalleryTests {
    /// Writes down what the gallery asked of it.
    private final class RecordingStage: PhotoGalleryStaging {
        var risen: [PhotoGallerySource] = []
        var fallen: [PhotoGallerySource] = []
        var endings: [PhotoGallery.Ending] = []

        func rise(from source: PhotoGallerySource) { risen.append(source) }

        func fall(from source: PhotoGallerySource, _ ending: PhotoGallery.Ending) {
            fallen.append(source)
            endings.append(ending)
        }
    }

    private static let first = PhotoGallerySource.hike(UUID())
    private static let second = PhotoGallerySource.hike(UUID())

    private let stage = RecordingStage()
    private let gallery: PhotoGallery

    init() {
        gallery = PhotoGallery { [stage] _, _ in stage }
    }

    @Test("a gallery opens on the photograph that was touched, with its bars up")
    func opensOnThePhotograph() {
        gallery.open(at: Self.first) { EmptyView() }

        #expect(gallery.isOpen)
        #expect(gallery.page == Self.first)
        #expect(gallery.showsBars)
        #expect(stage.risen == [Self.first])
    }

    /// Two taps land before the first has drawn anything, and one gallery is
    /// what a hiker asked for.
    @Test("a second tap opens nothing over the first")
    func opensOnce() {
        gallery.open(at: Self.first) { EmptyView() }
        gallery.open(at: Self.second) { EmptyView() }

        #expect(gallery.page == Self.first)
        #expect(stage.risen == [Self.first])
    }

    /// The strip underneath keeps the page in view, so what it flies back into
    /// is the tile of the photograph the hiker stopped on.
    @Test("a gallery closes from the photograph it was turned to")
    func closesFromThePageItIsOn() {
        gallery.open(at: Self.first) { EmptyView() }
        gallery.turn(to: Self.second)
        #expect(gallery.page == Self.second)

        gallery.close()

        #expect(!gallery.isOpen)
        #expect(stage.fallen == [Self.second])
        #expect(stage.endings == [.returning])
        #expect(gallery.mapRequests == 0, "nobody asked for the map")
    }

    @Test("closing a gallery that is not open asks for nothing")
    func closesOnce() {
        gallery.close(.revealingTheMap)
        #expect(stage.endings.isEmpty)
        #expect(gallery.mapRequests == 0)

        gallery.open(at: Self.first) { EmptyView() }
        gallery.close()
        gallery.close(.givingWay)
        #expect(stage.endings == [.returning], "the way it went first is the way it went")
    }

    /// What a card over the map lowers itself on — see ``HikePlaceAroundCard``.
    @Test("Show on Map counts as one request each time")
    func showOnMapIsCounted() {
        for count in 1...2 {
            gallery.open(at: Self.first) { EmptyView() }
            gallery.close(.revealingTheMap)
            #expect(gallery.mapRequests == count)
        }
        #expect(stage.endings == [.revealingTheMap, .revealingTheMap])
    }

    @Test("a tap takes the bars away and brings them back, and the next gallery has them")
    func tapTogglesTheBars() {
        gallery.open(at: Self.first) { EmptyView() }

        gallery.toggleBars(isVoiceOverRunning: false)
        #expect(!gallery.showsBars)
        gallery.toggleBars(isVoiceOverRunning: false)
        #expect(gallery.showsBars)

        gallery.toggleBars(isVoiceOverRunning: false)
        gallery.close()
        gallery.open(at: Self.second) { EmptyView() }
        #expect(gallery.showsBars)
    }

    /// The way out is on the bars, and somebody who cannot see that they went
    /// cannot see how to get them back.
    @Test("VoiceOver keeps the bars, and can bring back ones already gone")
    func voiceOverKeepsTheBars() {
        gallery.open(at: Self.first) { EmptyView() }

        gallery.toggleBars(isVoiceOverRunning: true)
        #expect(gallery.showsBars)

        gallery.toggleBars(isVoiceOverRunning: false)
        gallery.toggleBars(isVoiceOverRunning: true)
        #expect(gallery.showsBars)
    }

    @Test("the same arrow key twice is two steps, and none reaches a gallery that is closed")
    func arrowKeysAreCounted() throws {
        gallery.turn(by: 1)
        #expect(gallery.step == nil)

        gallery.open(at: Self.first) { EmptyView() }
        gallery.turn(by: 1)
        let once = try #require(gallery.step)
        gallery.turn(by: 1)
        let twice = try #require(gallery.step)
        #expect(once.offset == twice.offset)
        #expect(once != twice, "the pager turns on a change")

        gallery.close()
        gallery.open(at: Self.second) { EmptyView() }
        #expect(gallery.step == nil, "a key pressed in the last gallery turns no page of this one")
    }
}
