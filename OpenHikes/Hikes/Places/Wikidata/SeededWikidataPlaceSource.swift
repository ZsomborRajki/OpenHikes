//
//  SeededWikidataPlaceSource.swift
//  OpenHikes
//
//  What Wikipedia says about ``SeededTrailPointSource``'s summit, under
//  `--ui-test-trail-points=seeded`. Only the network is faked: the words, the
//  link and the photograph go through the real lookup, section and credit.
//

import CoreGraphics
import Foundation
import OpenHikesData

#if DEBUG

nonisolated struct SeededWikidataPlaceSource: WikidataPlaceSourcing {
    /// Wikidata's own sandbox, so the one id that could ever leave a seeded
    /// launch names nothing real.
    static let item = "Q4115189"

    static let article = WikipediaArticle(
        title: "Thumsee Kopf",
        extract: """
        Thumsee Kopf is a wooded summit above the Thumsee, a small lake west of Bad Reichenhall. \
        A path climbs to it from the lake's eastern shore.
        """,
        url: articleURL,
        language: "en"
    )

    static let author = "Lena Gruber"
    static let licenseName = "CC BY 4.0"

    /// A frame the seeded Commons photographs do not use.
    private static let frame = 12
    /// The width Commons' thumbnails are fetched at, and a landscape's height.
    private static let frameWidth = 960.0
    private static let frameHeight = 640.0
    private static let frameSize = CGSize(width: frameWidth, height: frameHeight)
    // swiftlint:disable force_unwrapping
    private static let articleURL = URL(string: "https://en.wikipedia.org/wiki/Wikipedia:Sandbox")!
    private static let licenseURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    private static let filePage = URL(string: "https://commons.wikimedia.org/wiki/File:Seeded_place_photo.jpg")!
    // swiftlint:enable force_unwrapping

    @concurrent
    func place(_ item: String) async -> WikidataPlace? {
        guard item == Self.item else { return nil }
        let photo = await SeededPhotoFixture.encodedImage(index: Self.frame, size: Self.frameSize).map { data in
            WikidataPhoto(
                credit: CommonsPhotoCredit(
                    author: Self.author,
                    license: HikePhotoLicense(name: Self.licenseName, url: Self.licenseURL, sourceURL: Self.filePage)
                ),
                imageData: data
            )
        }
        return WikidataPlace(item: item, article: Self.article, photo: photo)
    }
}

#endif
