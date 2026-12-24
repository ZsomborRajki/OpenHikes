//
//  CommunityMapPreviewPhotoPinsTests.swift
//  OpenHikesTests
//
//  The pins the map stands where the open preview's photographs were taken.
//
//  They point at **files**, downloaded into a directory the previewing screen
//  deletes on its way out, so a pin that outlived its preview would be a camera
//  standing on the map over a file that has gone. Every assertion below is
//  therefore about retirement as much as about arrival.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Community map preview photo pins")
struct CommunityMapPreviewPhotoPinsTests {
    private static let hikeDate = Date(timeIntervalSince1970: 1_700_000_000)

    private static func photos(_ count: Int, from: Int = 0) -> [CommunityPreviewPhoto] {
        (from..<(from + count)).map { index in
            CommunityPreviewPhoto(
                index: index,
                latitude: 47.6 + Double(index) / 100,
                longitude: 12.8 + Double(index) / 100,
                capturedAt: hikeDate.addingTimeInterval(Double(index) * 60),
                fileURL: file(index)
            )
        }
    }

    /// What a tapped pin opened. A class because the closure the preview keeps
    /// escapes, and a captured `var` cannot be written from one.
    private final class OpenedPhotos {
        var files: [URL] = []
    }

    /// The file of the photograph a test pins at `index`, as ``photos(_:from:)``
    /// names it.
    private static func file(_ index: Int) -> URL {
        URL(fileURLWithPath: "/tmp/community-preview/photo-\(index).jpeg")
    }

    /// A browser that has browsed, so nothing below is asserting against an
    /// object that never started.
    private func browsing() async -> CommunityBrowser {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        return browser
    }

    /// The loop the photographs were missing: a strip that could only count
    /// them, beside a map that now says where each one is.
    @Test("the open preview's photographs reach the map")
    func theOpenPreviewsPhotographsReachTheMap() {
        let listing = CommunityListing.stub(id: "ridge")
        let preview = CommunityMapPreview()

        preview.opened(listing)
        preview.photosLoaded(Self.photos(3), of: listing, onOpen: nil)

        #expect(preview.photoPins.map(\.index) == [0, 1, 2])
        #expect(preview.photoPins.first?.coordinate.latitude == 47.6)
    }

    /// Nothing is on the map until a preview is up, which is what keeps this
    /// layer off a browse: a page of results has no pins, because a
    /// photograph's coordinate lives in a submission's pins asset that only
    /// the screen opening the hike ever downloads.
    @Test("a browse with no preview open draws no photo pins")
    func aBrowseAloneDrawsNoPins() async {
        let browser = await browsing()

        #expect(browser.preview.photoPins.isEmpty)
    }

    /// The same matching rule the line follows. A fetch that lands after the
    /// hiker backed out has nowhere to go — and here it would be worse than a
    /// stray line, since it names files the screen has already deleted.
    @Test("photographs arriving after the preview closes are ignored")
    func latePhotographsAreIgnored() {
        let listing = CommunityListing.stub(id: "ridge")
        let preview = CommunityMapPreview()

        preview.opened(listing)
        preview.closed(listing)
        preview.photosLoaded(Self.photos(2), of: listing, onOpen: nil)

        #expect(preview.photoPins.isEmpty)
    }

    /// Photographs published for a hike that is not the one on screen belong
    /// to nothing the map is drawing.
    @Test("photographs for another hike are ignored")
    func photographsForAnotherHikeAreIgnored() {
        let open = CommunityListing.stub(id: "ridge")
        let other = CommunityListing.stub(id: "summit", submissionID: "submission-2")
        let preview = CommunityMapPreview()

        preview.opened(open)
        preview.photosLoaded(Self.photos(2), of: other, onOpen: nil)

        #expect(preview.photoPins.isEmpty)
    }

    /// A map pin can push a second preview over an open one, and the first
    /// screen's `onDisappear` arrives *after* the second has appeared. Opening
    /// is therefore what retires the previous preview's pins — waiting for the
    /// close would leave the old hike's cameras standing on the new hike's
    /// trail, pointing at files the departing screen is deleting.
    @Test("opening another preview retires the previous one's pins")
    func openingAnotherPreviewRetiresThePins() {
        let first = CommunityListing.stub(id: "ridge")
        let second = CommunityListing.stub(id: "summit", submissionID: "submission-2")
        let preview = CommunityMapPreview()

        preview.opened(first)
        preview.photosLoaded(Self.photos(3), of: first, onOpen: nil)
        preview.opened(second)

        #expect(preview.photoPins.isEmpty)

        preview.photosLoaded(Self.photos(1, from: 7), of: second, onOpen: nil)
        #expect(preview.photoPins.map(\.index) == [7])
    }

    /// The map is a way into a stranger's gallery now, not only an answer to
    /// *where*: somebody who has found a photograph on the map has already
    /// decided which one they want, and sending them back to the strip to find
    /// it again is asking them to do the pin's work twice.
    @Test("tapping a pin's picture opens the gallery at that photograph")
    func tappingAPinOpensItsPhotograph() {
        let listing = CommunityListing.stub(id: "ridge")
        let preview = CommunityMapPreview()
        let opened = OpenedPhotos()

        preview.opened(listing)
        preview.photosLoaded(Self.photos(3), of: listing) { opened.files.append($0) }
        preview.openPhoto(Self.file(2))

        #expect(opened.files == [Self.file(2)])
    }

    /// The same guard the pins themselves keep: these point at files the
    /// previewing screen deletes on its way out, so a tap that lands after it
    /// has gone must not open a gallery of them over whatever replaced it.
    @Test("a tap that lands after the preview closed opens nothing")
    func aTapAfterTheCloseOpensNothing() {
        let listing = CommunityListing.stub(id: "ridge")
        let preview = CommunityMapPreview()
        let opened = OpenedPhotos()

        preview.opened(listing)
        preview.photosLoaded(Self.photos(3), of: listing) { opened.files.append($0) }
        preview.closed(listing)
        preview.openPhoto(Self.file(1))

        #expect(opened.files.isEmpty)
    }

    /// Retired with the pins when one preview replaces another, or a camera on
    /// the new hike's map would open a page of the old hike's gallery.
    @Test("opening another preview retires the previous one's opener")
    func openingAnotherPreviewRetiresTheOpener() {
        let first = CommunityListing.stub(id: "ridge")
        let second = CommunityListing.stub(id: "summit", submissionID: "submission-2")
        let preview = CommunityMapPreview()
        let opened = OpenedPhotos()

        preview.opened(first)
        preview.photosLoaded(Self.photos(3), of: first) { opened.files.append($0) }
        preview.opened(second)
        preview.openPhoto(Self.file(1))

        #expect(opened.files.isEmpty)
    }

    /// A screen whose strip decides what stays rather than showing what is
    /// there publishes pins with nothing behind them — see
    /// ``CommunityPhotoReviewView``. Tapping one must be a no-op, not a crash.
    @Test("pins published with no opener open nothing")
    func pinsWithNoOpenerOpenNothing() {
        let listing = CommunityListing.stub(id: "ridge")
        let preview = CommunityMapPreview()

        preview.opened(listing)
        preview.photosLoaded(Self.photos(2), of: listing, onOpen: nil)
        preview.openPhoto(Self.file(0))

        #expect(preview.photoPins.map(\.index) == [0, 1])
    }

    /// Pressing *Show on map*, dismissing the callout and pressing it again is
    /// two requests — the reason the request carries a token at all.
    @Test("asking for the same pin twice is two requests")
    func askingForTheSamePinTwiceIsTwoRequests() {
        let preview = CommunityMapPreview()

        preview.selectPhotoPin(Self.file(1))
        let first = preview.photoPinSelection
        preview.selectPhotoPin(Self.file(1))

        #expect(first != nil)
        #expect(preview.photoPinSelection != first)
        #expect(preview.photoPinSelection?.file == Self.file(1))
    }

    /// Backing out of a preview takes its pins with it, because the files
    /// behind them go at the same moment.
    @Test("closing the preview takes its pins off the map")
    func closingThePreviewTakesThePinsOff() {
        let listing = CommunityListing.stub(id: "ridge")
        let preview = CommunityMapPreview()

        preview.opened(listing)
        preview.photosLoaded(Self.photos(2), of: listing, onOpen: nil)
        preview.closed(listing)

        #expect(preview.photoPins.isEmpty)
    }

    /// The close that arrives from a screen being torn down behind its
    /// replacement must not empty the replacement's map.
    @Test("an unmatched close leaves the open preview's pins alone")
    func anUnmatchedCloseLeavesThePinsAlone() {
        let first = CommunityListing.stub(id: "ridge")
        let second = CommunityListing.stub(id: "summit", submissionID: "submission-2")
        let preview = CommunityMapPreview()

        preview.opened(first)
        preview.opened(second)
        preview.photosLoaded(Self.photos(2), of: second, onOpen: nil)
        // The first screen finally disappears, after the second appeared.
        preview.closed(first)

        #expect(preview.photoPins.map(\.index) == [0, 1])
    }

    /// What a reviewer striking a photograph off looks like from here: the
    /// same preview, a shorter set. The pins and the strip have to keep
    /// describing the same photographs, or the map is offering to remove one
    /// that is already gone.
    @Test("republishing a shorter set replaces the pins rather than adding to them")
    func republishingAShorterSetReplacesThePins() {
        let listing = CommunityListing.stub(id: "ridge")
        let preview = CommunityMapPreview()

        preview.opened(listing)
        preview.photosLoaded(Self.photos(3), of: listing, onOpen: nil)
        preview.photosLoaded(Self.photos(3).filter { $0.index != 1 }, of: listing, onOpen: nil)

        #expect(preview.photoPins.map(\.index) == [0, 2])
    }

    /// Hiding the list is about the list. The preview is a screen on top of
    /// it, still showing the photographs these pins are for.
    @Test("hiding the section leaves the open preview's pins alone")
    func hidingTheSectionKeepsThePins() async {
        let listing = CommunityListing.stub(id: "ridge")
        let browser = await browsing()
        browser.preview.opened(listing)
        browser.preview.photosLoaded(Self.photos(2), of: listing, onOpen: nil)

        browser.stopBrowsing()

        #expect(browser.preview.photoPins.map(\.index) == [0, 1])
    }
}
