//
//  CommunitySharePhotoGalleryTests.swift
//  OpenHikesTests
//
//  The share form's gallery, hosted over a form that works out which
//  photographs go in its own body, as both send forms do. A page turned must
//  not work them out again, and a picture struck off must reach the gallery
//  through the form's pass without moving the page the hiker is on.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

@MainActor
@Suite("Community share photo gallery")
struct CommunitySharePhotoGalleryTests {
    private static let photoCount = CommunityPublisher.maximumPhotos + 1

    @Test("a page turned builds no choices, and a picture struck off builds them once and keeps the page")
    func onlyAChangedChoiceIsWorkedOut() async throws {
        let photos = (0..<Self.photoCount).map { index in
            HikePhoto(capturedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 60))
        }
        let state = GalleryState()
        let builds = BodyCounter()
        let sandbox = PhotoStoreSandbox()
        let window = try Self.host(
            GalleryProbe(photos: photos, store: sandbox.store, builds: builds, state: state)
        )
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        state.viewed = photos[0].id
        await settleDelegateHop(until: "the gallery is up at the first photograph") {
            Self.bar(in: window)?.title == "1 of \(Self.photoCount)" && Self.pager(in: window) != nil
        }
        let opened = builds.count
        #expect(opened > 0, "precondition: the form worked the choices out")

        let pager = try #require(Self.pager(in: window))
        for page in 2...4 {
            Self.drag(pager, toPage: page)
            await settleDelegateHop(until: "the gallery is on page \(page)") {
                Self.bar(in: window)?.title == "\(page) of \(Self.photoCount)"
            }
        }
        #expect(builds.count == opened, "a page turned moves none of what the choices are made from")

        state.excluded = Set(photos.prefix(2).map(\.id))
        await settleDelegateHop(until: "the form worked the choices out again") {
            builds.count > opened
        }
        // The tally is the bar's subtitle, which a bar has from iOS 26 on.
        if #available(iOS 26.0, *) {
            await settleDelegateHop(until: "the gallery counts what the form now sends") {
                Self.bar(in: window)?.subtitle == "\(Self.photoCount - 2) of \(Self.photoCount) shared"
            }
        }
        #expect(builds.count == opened + 1)
        #expect(Self.bar(in: window)?.title == "4 of \(Self.photoCount)", "the page is kept")
    }

    private static func host(_ view: some View) throws -> UIWindow {
        let scene = try #require(
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    /// What the bar over the gallery says.
    private static func bar(in window: UIWindow) -> UINavigationItem? {
        window.layoutIfNeeded()
        return views(of: UINavigationBar.self, in: window).first?.topItem
    }

    /// Turns to a page as a finger does. The scroll view's delegate has to
    /// hear of a drag, or SwiftUI never writes the scroll position.
    private static func drag(_ pager: UIScrollView, toPage page: Int) {
        pager.delegate?.scrollViewWillBeginDragging?(pager)
        pager.contentOffset.x = pager.bounds.width * CGFloat(page - 1)
        pager.delegate?.scrollViewDidEndDragging?(pager, willDecelerate: false)
    }

    /// The gallery's pages, told from the form's own list by being wider than
    /// the window.
    private static func pager(in window: UIWindow) -> UIScrollView? {
        views(of: UIScrollView.self, in: window).first { $0.contentSize.width > $0.bounds.width * 2 }
    }

    private static func views<V: UIView>(of type: V.Type, in view: UIView) -> [V] {
        (view as? V).map { [$0] } ?? view.subviews.flatMap { views(of: type, in: $0) }
    }
}

/// What a send form holds in its `@State` for this.
@Observable
private final class GalleryState {
    var excluded: Set<UUID> = []
    var viewed: UUID?
}

/// A send form cut down to its gallery, counting each time it works out which
/// photographs go.
private struct GalleryProbe: View {
    let photos: [HikePhoto]
    let store: HikePhotoStore
    let builds: BodyCounter
    @Bindable var state: GalleryState

    var body: some View {
        NavigationStack {
            Text(verbatim: "form")
                .communitySharePhotoGallery(
                    $state.viewed,
                    choices: choices(),
                    excluded: $state.excluded,
                    store: store,
                    isSending: false
                )
        }
    }

    private func choices() -> CommunitySharePhotoChoices {
        builds.record()
        return CommunitySharePhotoChoices(photos: photos, excluding: state.excluded, files: .unasked)
    }
}
