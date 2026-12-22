//
//  SheetCommonsPhotoTests.swift
//  OpenHikesTests
//
//  Opening a Wikimedia Commons photograph the *Community* tab found, or a
//  group of them: each screen is pushed through
//  ``SheetPresentation/showCommonsPhoto(_:)`` or
//  ``SheetPresentation/showCommonsPhotos(_:)`` on the terms a shared hike's
//  preview is — never twice, and a jump rather than a step deeper — and a
//  photograph is the same screen whatever search downloaded it. A photograph
//  opened from a group's grid is the one step deeper, and goes over it; the
//  gallery a photograph's screen opens is one step deeper again, and holds
//  the page it is on for as long as it is pushed. A photograph's screen
//  brings it into view once a push, whichever host draws it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

@MainActor
@Suite("Sheet Commons photo pushes")
struct SheetCommonsPhotoTests {
    private static func photo(_ page: Int, downloadedAs file: String = "a") -> CommonsPhoto {
        CommonsPhoto(
            pin: CommunityPhotoPin(
                capturedAt: Date(timeIntervalSince1970: 1_600_000_000),
                coordinate: CLLocationCoordinate2D(latitude: 47.6, longitude: 13.0)
            ),
            fileURL: URL(filePath: "/tmp/community-commons/\(file)/commons-\(page).jpeg"),
            credit: CommonsPhotoCredit(
                author: nil,
                license: HikePhotoLicense(
                    name: "CC0",
                    url: nil,
                    sourceURL: URL(string: "https://commons.wikimedia.org/wiki/File:\(page).jpg")
                        ?? URL(filePath: "/")
                )
            )
        )
    }

    @Test("a photograph is its Commons page, whichever search downloaded it")
    func identityIsThePage() {
        let first = SheetRoute.commonsPhoto(Self.photo(1, downloadedAs: "a"))
        let again = SheetRoute.commonsPhoto(Self.photo(1, downloadedAs: "b"))

        #expect(first == again)
        #expect(first.hashValue == again.hashValue)
        #expect(first != .commonsPhoto(Self.photo(2)))
    }

    @Test("opening a photograph pushes its screen, once")
    func opensOnce() {
        let presentation = SheetPresentation(detent: .medium)

        presentation.showCommonsPhoto(Self.photo(1))
        presentation.showCommonsPhoto(Self.photo(1))

        #expect(presentation.path == [.commonsPhoto(Self.photo(1))])
    }

    @Test("another photograph replaces the first rather than stacking onto it")
    func anotherReplaces() {
        let presentation = SheetPresentation(detent: .medium)

        presentation.showCommonsPhoto(Self.photo(1))
        presentation.showCommonsPhoto(Self.photo(2))

        #expect(presentation.path == [.commonsPhoto(Self.photo(2))])
    }

    @Test("a photograph and a shared hike's preview replace each other")
    func previewsReplacePhotographs() {
        let listing = CommunityListing.stub(id: "pilis")
        let presentation = SheetPresentation(detent: .medium)

        presentation.showCommunityHike(listing)
        presentation.showCommonsPhoto(Self.photo(1))
        #expect(presentation.path == [.commonsPhoto(Self.photo(1))])

        presentation.showCommunityHike(listing)
        #expect(presentation.path == [.communityHike(listing)])
    }

    /// The three ways in keep one stack: a hike's preview, a group's grid
    /// with the photograph it opened, and the next hike's preview each
    /// replace what was there, and the hiker's own hike under them stays.
    @Test("a hike, a group and another hike replace each other over an owned hike")
    func hikeGroupHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let first = CommunityListing.stub(id: "pilis")
        let second = CommunityListing.stub(id: "ridge", submissionID: "submission-2")
        let group = [Self.photo(1), Self.photo(2)]
        let presentation = SheetPresentation(detent: .medium)
        presentation.path = [.hike(hike)]

        presentation.showCommunityHike(first)
        #expect(presentation.path == [.hike(hike), .communityHike(first)])

        presentation.showCommonsPhotos(group)
        #expect(presentation.path == [.hike(hike), .commonsPhotos(group)])

        // What a tile does — see `MapSheet+CommonsPhotos.swift`.
        presentation.path.append(.commonsPhoto(Self.photo(2)))
        presentation.showCommunityHike(second)
        #expect(presentation.path == [.hike(hike), .communityHike(second)])
        #expect(!presentation.isPresentingCommunityHike(first))
    }

    /// The pin of the screen in front, tapped again: the stack, and the
    /// sheet the hiker left it at, stay as they are, whichever kind it is.
    @Test("tapping the pin of the preview in front changes nothing, whichever kind it is")
    func repeatedTapInFront() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let routes: [SheetRoute] = [
            .communityHike(CommunityListing.stub(id: "pilis")),
            .commonsPhoto(Self.photo(1)),
            .commonsPhotos([Self.photo(1), Self.photo(2)]),
        ]

        for route in routes {
            let presentation = SheetPresentation(detent: .medium)
            presentation.path = [.hike(hike)]

            presentation.showCommunityPreview(route)
            presentation.detent = SheetPresentation.compactDetent
            presentation.showCommunityPreview(route)

            #expect(presentation.path == [.hike(hike), route])
            #expect(presentation.isCompact, "a tap on the screen in front moves nothing")
        }
    }

    @Test("a photograph's screen and a group's grid are nobody's hike")
    func routeFacts() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        for route in [SheetRoute.commonsPhoto(Self.photo(1)), .commonsPhotos([Self.photo(1), Self.photo(2)])] {
            #expect(!route.shows(hikeID: hike.id))
            #expect(route.isCommunityPreview)
        }
    }

    @Test("a group is its photographs' pages, whichever search downloaded them")
    func groupIdentityIsThePages() {
        let first = SheetRoute.commonsPhotos([Self.photo(1, downloadedAs: "a"), Self.photo(2, downloadedAs: "a")])
        let again = SheetRoute.commonsPhotos([Self.photo(1, downloadedAs: "b"), Self.photo(2, downloadedAs: "b")])

        #expect(first == again)
        #expect(first.hashValue == again.hashValue)
        #expect(first != .commonsPhotos([Self.photo(1), Self.photo(3)]))
        #expect(first != .commonsPhoto(Self.photo(1)))
    }

    @Test("a group opens once, and its pin again comes back to its grid from a photograph over it")
    func groupOpensOnce() {
        let group = [Self.photo(1), Self.photo(2)]
        let presentation = SheetPresentation(detent: .medium)

        presentation.showCommonsPhotos(group)
        presentation.showCommonsPhotos(group)
        #expect(presentation.path == [.commonsPhotos(group)])

        // What a tile does — see `MapSheet+CommonsPhotos.swift`.
        presentation.path.append(.commonsPhoto(Self.photo(2)))
        presentation.showCommonsPhotos(group)
        #expect(presentation.path == [.commonsPhotos(group)])
    }

    @Test("a group, a photograph and a shared hike's preview replace each other")
    func groupsReplaceAndAreReplaced() {
        let listing = CommunityListing.stub(id: "pilis")
        let group = [Self.photo(1), Self.photo(2)]
        let presentation = SheetPresentation(detent: .medium)

        presentation.showCommunityHike(listing)
        presentation.showCommonsPhotos(group)
        #expect(presentation.path == [.commonsPhotos(group)])

        // A pin tapped over a photograph opened from the grid replaces both.
        presentation.path.append(.commonsPhoto(Self.photo(1)))
        presentation.showCommonsPhoto(Self.photo(3))
        #expect(presentation.path == [.commonsPhoto(Self.photo(3))])

        presentation.showCommonsPhotos(group)
        #expect(presentation.path == [.commonsPhotos(group)])

        presentation.showCommunityHike(listing)
        #expect(presentation.path == [.communityHike(listing)])
    }

    /// A rotation builds the photograph's screen again in the other host, and
    /// that must not take the camera off what the hiker moved it to — see
    /// ``CommonsPhotoView``.
    @Test("a photograph's screen frames it once a push, however often it is built")
    func framesOncePerPush() {
        let presentation = SheetPresentation(detent: .medium)
        let screen = SheetRoute.commonsPhoto(Self.photo(1))
        presentation.showCommonsPhoto(Self.photo(1))

        #expect(presentation.claimsFirstFraming(of: screen))
        presentation.layout = .sidePanel
        #expect(!presentation.claimsFirstFraming(of: screen))

        // Replaced by another photograph and opened again: a new push.
        presentation.showCommonsPhoto(Self.photo(2))
        presentation.showCommonsPhoto(Self.photo(1))
        #expect(presentation.claimsFirstFraming(of: screen))
    }

    /// The group stays on the path under a photograph opened from its grid,
    /// so Back finds it framed. That its screen asks this at all is
    /// ``SheetFirstFramingTests``'.
    @Test("a group's grid frames it once a push, with a photograph opened over it and closed")
    func aGroupFramesOncePerPush() {
        let presentation = SheetPresentation(detent: .medium)
        let group = [Self.photo(1), Self.photo(2)]
        let screen = SheetRoute.commonsPhotos(group)
        presentation.showCommonsPhotos(group)

        #expect(presentation.claimsFirstFraming(of: screen))
        presentation.path.append(.commonsPhoto(Self.photo(2)))
        presentation.path.removeLast()
        #expect(!presentation.claimsFirstFraming(of: screen))

        // Another group, and the first again: a push each.
        let other = [Self.photo(3), Self.photo(4)]
        presentation.showCommonsPhotos(other)
        #expect(presentation.claimsFirstFraming(of: .commonsPhotos(other)))
        presentation.showCommonsPhotos(group)
        #expect(presentation.claimsFirstFraming(of: screen))
    }
}
