//
//  WikidataPlaceSection.swift
//  OpenHikes
//
//  The part of a place card that reads from Wikimedia: the item's photograph,
//  the article's opening, and the way to the rest of it.
//
//  The licenses ask for the credits, each where its work is: the photograph
//  carries its own, and the article's words are followed by the link to the
//  article and a row naming their license.
//

import OpenHikesData
import SwiftUI

struct WikidataPlaceSection: View {
    let place: WikidataPlace

    /// The license of Wikipedia's words, in every language this app reads:
    /// every Wikipedia moved to version 4.0 in June 2023.
    static let textLicenseName = "CC BY-SA 4.0"
    // swiftlint:disable:next force_unwrapping
    static let textLicenseURL = URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!

    /// How many lines of the opening are shown before the link takes over.
    static let extractLineLimit = 10

    var body: some View {
        PlaceCardList(title: place.heading) {
            if let photo = place.photo {
                WikidataPlacePhotoView(photo: photo, subject: place.article?.title)
            }
            if let article = place.article {
                Text(article.extract)
                    .font(.body)
                    .lineLimit(Self.extractLineLimit)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier("wikidata-place-extract")
                // The row's height and hit shape inside the label, as the
                // card's *View on OpenStreetMap* has them.
                Link(destination: article.url) {
                    Label("Read on Wikipedia", systemImage: "arrow.up.right.square")
                        .trailPlaceRow()
                        .contentShape(.rect)
                }
                .accessibilityIdentifier("wikidata-place-article-link")
                TrailPlaceLinkRow(
                    label: String(localized: "Text License"),
                    title: Self.textLicenseName,
                    destination: Self.textLicenseURL
                )
                .accessibilityIdentifier("wikidata-place-text-license")
            }
        }
    }
}

/// The item's photograph across the card, with its credit over it. Its own
/// view, so the decode and the pass that draws it belong to it and not to the
/// card.
struct WikidataPlacePhotoView: View {
    let photo: WikidataPhoto
    /// The article's title, or `nil` when there is no article to name the
    /// photograph by.
    let subject: String?

    /// Fixed, so the space is the same whether the photograph has decoded yet
    /// or not.
    static let height: CGFloat = 180
    private static let cornerRadius: CGFloat = 10
    private static let creditInset: CGFloat = 8

    @State private var image: Image?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image {
                    image
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .photoTileClip(cornerRadius: Self.cornerRadius)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier("wikidata-place-photo")
            // After the picture's own element, so the credit is an element of
            // its own.
            .overlay(alignment: .bottomLeading) {
                PhotoLicenseCredit(author: photo.credit.author, license: photo.credit.license)
                    .padding(Self.creditInset)
            }
            .padding(.vertical, 12)
            // Keyed by the file, so a card handed another place's photograph
            // never shows the last one's.
            .task(id: photo.credit.license.sourceURL) {
                image = nil
                await WikidataPlaceLookup.image(from: photo.imageData) { image = $0 }
            }
    }

    private var label: Text {
        subject.map { Text("Photo of \($0)") } ?? Text("Photo")
    }
}
