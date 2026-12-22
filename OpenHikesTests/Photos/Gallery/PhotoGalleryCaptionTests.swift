//
//  PhotoGalleryCaptionTests.swift
//  OpenHikesTests
//
//  What the foot of a full-screen photograph says. For one from Wikimedia
//  Commons that is the credit its licence asks for, so each part of it is held
//  here: who took it, the licence by name with a link to it, and a link to
//  where the picture came from. See ``PhotoGalleryCaption``.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Photo gallery caption")
struct PhotoGalleryCaptionTests {
    private static let page = URL(filePath: "/wiki/File:Summit.jpg")
    private static let licensePage = URL(filePath: "/licenses/by-sa/4.0/")
    private static let takenOn = Date(timeIntervalSince1970: 1_750_000_000)

    private static func license(url: URL? = licensePage) -> HikePhotoLicense {
        HikePhotoLicense(name: "CC BY-SA 4.0", url: url, sourceURL: page)
    }

    private static func galleryPhoto(
        contribution: CommunityPhotoAttribution? = nil,
        commons: CommonsPhotoCredit? = nil
    ) -> CommunityGalleryPhoto {
        CommunityGalleryPhoto(
            index: 0,
            pin: nil,
            fileURL: URL(filePath: "/tmp/photo-0.jpeg"),
            contribution: contribution,
            commons: commons
        )
    }

    private static func contribution(credit: String?) -> CommunityPhotoAttribution {
        CommunityPhotoAttribution(
            contributionID: "c1",
            photoSubmissionID: "s1",
            credit: credit,
            authorID: "author-2"
        )
    }

    /// The three things every Commons licence asks for, in the words on
    /// screen and not behind a menu.
    @Test("a Commons photograph names its author and its licence, and links both the licence and the file")
    func commonsCredit() {
        let caption = PhotoGalleryCaption.commons(author: "Lukas Moser", license: Self.license())

        #expect(caption.headline == "From Wikimedia Commons")
        #expect(caption.sourceLink == .init(words: "Wikimedia Commons", url: Self.page))
        #expect(caption.detail == "Photo by Lukas Moser")
        #expect(caption.licenseLink == .init(words: "CC BY-SA 4.0", url: Self.licensePage))
    }

    @Test("a file page that names nobody still names its licence")
    func commonsWithoutAnAuthor() {
        let caption = PhotoGalleryCaption.commons(author: nil, license: Self.license())

        #expect(caption.detail == nil)
        #expect(caption.licenseLink?.words == "CC BY-SA 4.0")
        #expect(caption.sourceLink?.url == Self.page)
    }

    @Test("a licence with no page of its own is named beside the author instead")
    func commonsWithoutALicensePage() {
        let credited = PhotoGalleryCaption.commons(author: "Lukas Moser", license: Self.license(url: nil))
        #expect(credited.detail == "Photo by Lukas Moser · CC BY-SA 4.0")
        #expect(credited.licenseLink == nil)

        let unnamed = PhotoGalleryCaption.commons(author: nil, license: Self.license(url: nil))
        #expect(unnamed.detail == "Photo · CC BY-SA 4.0")
    }

    @Test("a hiker's own photograph says when it was taken, and of which hike it is")
    func ownPhotograph() {
        let caption = PhotoGalleryCaption.photo(HikePhoto(capturedAt: Self.takenOn), of: "Ridge Loop")

        #expect(caption.headline == HikeFormat.timestamp(Self.takenOn))
        #expect(caption.detail == "Ridge Loop")
        #expect(caption.sourceLink == nil)
        #expect(caption.licenseLink == nil)
    }

    @Test("a photograph saved from a shared trail names who took it")
    func importedPhotograph() {
        let photo = HikePhoto(
            capturedAt: Self.takenOn,
            importedFromListingID: "listing-1",
            importedAuthorName: "Anna"
        )
        let caption = PhotoGalleryCaption.photo(photo, of: "Ridge Loop")

        #expect(caption.headline == "Photo by Anna")
        #expect(caption.detail == "Ridge Loop")
        #expect(caption.sourceLink == nil)
        #expect(caption.licenseLink == nil)
    }

    @Test("a Commons photograph kept on a hike is credited as it is everywhere else")
    func keptCommonsPhotograph() {
        let photo = HikePhoto(
            capturedAt: Self.takenOn,
            importedAuthorName: "Lukas Moser",
            license: Self.license()
        )

        #expect(
            PhotoGalleryCaption.photo(photo, of: "Ridge Loop")
                == .commons(author: "Lukas Moser", license: Self.license())
        )
    }

    @Test("a shared hike's own photographs are its author's, and a contributed one its contributor's")
    func sharedPhotographs() {
        let listing = CommunityListing.stub()

        let own = PhotoGalleryCaption.photo(Self.galleryPhoto(), of: listing)
        #expect(own?.headline == "Photo by \(listing.authorName)")
        #expect(own?.detail == listing.title)

        let contributed = PhotoGalleryCaption.photo(
            Self.galleryPhoto(contribution: Self.contribution(credit: "Cass")),
            of: listing
        )
        #expect(contributed?.headline == "Photo by Cass")
    }

    /// Their picture under the hike author's name would be a credit to
    /// somebody who did not take it.
    @Test("a contributor who gave no name is not credited as the hike's author")
    func unnamedContributor() {
        let listing = CommunityListing.stub()
        let caption = PhotoGalleryCaption.photo(
            Self.galleryPhoto(contribution: Self.contribution(credit: nil)),
            of: listing
        )

        #expect(caption?.headline == listing.title)
        #expect(caption?.detail == nil)
    }

    @Test("a Commons photograph of a shared hike is credited to Commons, and one of no hike too")
    func sharedCommonsPhotograph() {
        let photo = Self.galleryPhoto(commons: CommonsPhotoCredit(author: "Lukas Moser", license: Self.license()))

        for listing in [CommunityListing.stub(), nil] {
            #expect(
                PhotoGalleryCaption.photo(photo, of: listing)
                    == .commons(author: "Lukas Moser", license: Self.license())
            )
        }
    }

    /// Croatian says *Wikimedia Commonsa*, and a link that stopped a letter
    /// short of the word would look like a mistake.
    @Test("the source's name is linked to the end of its word, whatever ending a language puts on it")
    func linkedWords() {
        #expect(PhotoGalleryCaption.word("Wikimedia Commons", in: "S Wikimedia Commonsa") == "Wikimedia Commonsa")
        #expect(PhotoGalleryCaption.word("Wikimedia Commons", in: "Von Wikimedia Commons") == "Wikimedia Commons")
        #expect(PhotoGalleryCaption.word("Wikimedia Commons", in: "Forrás: Wikimédia") == "Forrás: Wikimédia")
    }
}
