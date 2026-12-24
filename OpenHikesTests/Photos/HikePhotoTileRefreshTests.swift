//
//  HikePhotoTileRefreshTests.swift
//  OpenHikesTests
//
//  A tile that could not have its photograph's file, under a full-screen page
//  that then gets it: the tile draws the photograph, and asks Commons nothing
//  of its own to do so. The tile and the page are in one window here, and in
//  two in the app.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Photo tiles after the gallery has the file", .timeLimit(.minutes(1)))
struct HikePhotoTileRefreshTests {
    private static let fileName = "Lac_glacier.jpg"

    private let gallery = PhotoGallery()
    private let commons: CommonsRefetchStub
    private let refetch: CommonsPhotoRefetch
    private let store: HikePhotoStore
    private let pages = Pages()

    init() {
        commons = CommonsRefetchStub(holdingDownloads: true)
        refetch = CommonsPhotoRefetch(transport: commons.transport)
        store = HikePhotoStore(storageRoot: Scratch.path(), commons: refetch)
    }

    @Test("a tile that was refused draws the photograph once a page has downloaded it, and has it to fly back into")
    func tileDrawsWhatAPageDownloaded() async throws {
        commons.releaseDownloads()
        let photo = CommonsRefetchStub.copy(of: Self.fileName)
        let window = try await hostRefusedTile(of: photo)
        defer { window.dismiss() }

        pages.open()
        await window.settle(until: "the page to be refused too") { pages.found == [false] }
        #expect(commons.questions.count == 2, "a refusal sets nobody asking again")

        commons.refuseQuestions(false)
        pages.open()
        await window.settle(until: "the tile to have the photograph") { canFlyBack(photo, in: window) }

        #expect(pages.found == [false, true])
        #expect(commons.questions.count == 3, "the page's question and none of the tile's")
        #expect(commons.downloads.count == 1)
    }

    /// The download goes on without its page, and the file is kept.
    @Test("a tile draws the photograph whose page was closed before its download arrived")
    func tileDrawsWhatAClosedPageDownloaded() async throws {
        let photo = CommonsRefetchStub.copy(of: Self.fileName)
        let window = try await hostRefusedTile(of: photo)
        defer { window.dismiss() }
        commons.refuseQuestions(false)
        pages.open()
        await window.settle(until: "the page's download to be out") { commons.heldDownloadCount == 1 }

        pages.close()
        await window.settle(until: "the page to have gone") { pages.isGone }
        commons.releaseDownloads()
        await window.settle(until: "the tile to have the photograph") { canFlyBack(photo, in: window) }

        #expect(pages.found.isEmpty, "the page went before it had an answer")
        #expect(commons.questions.count == 2, "the page's question and none of the tile's")
        #expect(commons.downloads.count == 1)
    }

    @Test("a photograph whose file could not be read says so until a page can read it, and is then drawn")
    func unreadableFileThatBecameReadable() async throws {
        let photo = Self.pinned(HikePhoto())
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("half a photograph".utf8).write(to: store.url(for: photo))
        let callout = try await callout(for: photo, saying: "unavailable")
        let window = try HostedWindow(probe(of: photo))
        defer { window.dismiss() }
        pages.open()
        await window.settle(until: "the page to find a file it cannot read") { pages.found == [true] }
        #expect(!canFlyBack(photo, in: window))
        #expect(callout.accessibilityLabel?.hasSuffix("unavailable") == true)

        try CommonsRefetchStub.thumbnail.write(to: store.url(for: photo), options: .atomic)
        pages.open()
        await window.settle(until: "the tile and the callout to have the photograph") {
            canFlyBack(photo, in: window) && callout.galleryAnchor.image != nil
        }

        #expect(callout.accessibilityLabel?.hasSuffix("unavailable") == false)
    }

    /// No strip need be on screen for this: the callout is what was touched.
    @Test("a pin's callout draws the photograph the page opened from it has downloaded")
    func calloutDrawsWhatAPageDownloaded() async throws {
        commons.releaseDownloads()
        commons.refuseQuestions(true)
        let photo = Self.pinned(CommonsRefetchStub.copy(of: Self.fileName))
        let callout = try await callout(for: photo, saying: "not downloaded")

        commons.refuseQuestions(false)
        let window = try HostedWindow(probe(of: photo, hasTile: false))
        defer { window.dismiss() }
        pages.open()
        await window.settle(until: "the callout to have the photograph") { callout.galleryAnchor.image != nil }

        #expect(callout.accessibilityLabel?.hasSuffix("not downloaded") == false)
        #expect(commons.questions.count == 2, "the page's question and none of the callout's")
        #expect(commons.downloads.count == 1)
    }

    private static func pinned(_ photo: HikePhoto) -> HikePhoto {
        var photo = photo
        photo.latitude = 47.6301
        photo.longitude = 12.8802
        return photo
    }

    /// The callout of `photo`'s pin, once it has found out why it has no
    /// picture.
    private func callout(for photo: HikePhoto, saying reason: String) async throws -> PhotoCalloutPreview {
        let pin = try #require(PhotoMapPin.pins(for: [photo]).first)
        let callout = PhotoCalloutPreview()
        callout.galleryAnchor.sources = gallery.sources
        callout.show(pin, store: store) { _ in /* unused */ }
        await settleDelegateHop(until: "the callout to say \"\(reason)\"") {
            callout.accessibilityLabel?.hasSuffix(reason) == true
        }
        return callout
    }

    /// A window with the photograph's tile in it, which Commons has refused.
    private func hostRefusedTile(of photo: HikePhoto) async throws -> HostedWindow {
        commons.refuseQuestions(true)
        let window = try HostedWindow(probe(of: photo))
        await settleDelegateHop(until: "Commons to have refused the tile") {
            window.render()
            guard commons.questions.count == 1 else { return false }
            return await refetch.waiterCount(for: Self.fileName) == 0
        }
        #expect(!canFlyBack(photo, in: window))
        return window
    }

    private func probe(of photo: HikePhoto, hasTile: Bool = true) -> TileAndPage {
        TileAndPage(photo: photo, store: store, gallery: gallery, pages: pages, hasTile: hasTile)
    }

    /// Whether the closing gallery would find the tile with its picture drawn.
    private func canFlyBack(_ photo: HikePhoto, in window: HostedWindow) -> Bool {
        guard let view = window.root?.view else { return false }
        return gallery.sources.anchor(for: .hike(photo.id), visibleIn: view) != nil
    }
}

/// Which page is up, and what the pages said of the photograph's file.
@Observable
private final class Pages {
    private(set) var current: Int?
    private(set) var isGone = false
    @ObservationIgnored var found: [Bool] = []
    @ObservationIgnored private var opened = 0

    /// Another page of the same photograph, which loads it from the start as
    /// *Try Again* does.
    func open() {
        opened += 1
        current = opened
    }

    func close() { current = nil }

    func wentAway() { isGone = current == nil }
}

private struct TileAndPage: View {
    let photo: HikePhoto
    let store: HikePhotoStore
    let gallery: PhotoGallery
    let pages: Pages
    let hasTile: Bool

    var body: some View {
        VStack {
            if hasTile {
                HikePhotoThumbnail(
                    photo: photo,
                    store: store,
                    size: PhotoTileMetrics.stripTileSize,
                    cornerRadius: PhotoTileMetrics.cornerRadius,
                    label: "Photo"
                )
            }
            if let page = pages.current {
                HikePhotoPage(photo: photo, store: store) { pages.found.append($0) }
                    .id(page)
                    .onDisappear { pages.wentAway() }
            }
        }
        .environment(\.photoGallery, gallery)
    }
}
