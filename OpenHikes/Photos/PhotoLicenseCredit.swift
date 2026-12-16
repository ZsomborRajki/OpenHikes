//
//  PhotoLicenseCredit.swift
//  OpenHikes
//
//  The credit a Wikimedia Commons photograph is owed, over the photograph at
//  the head of a card. A full-screen one says it at its foot instead — see
//  ``PhotoGalleryCaption``.
//
//  Every licence Commons accepts asks the same three things of anybody showing
//  the picture: name who took it, name the licence and link to it, and link to
//  where it came from. So this is a capsule rather than a caption — the first
//  two in words, and both links one tap away in a menu. See
//  ``HikePhotoLicense``.
//

import OpenHikesData
import SwiftUI

/// Who took a Commons photograph and what they shared it under, with the way
/// to the photograph's page and to the licence.
struct PhotoLicenseCredit: View {
    /// The author as the file page names them, or `nil` when it names nobody
    /// — the capsule then says the licence alone and the page says the rest.
    let author: String?
    let license: HikePhotoLicense

    var body: some View {
        Menu {
            Link(destination: license.sourceURL) {
                Label("View on Wikimedia Commons", systemImage: "photo.on.rectangle")
            }
            if let url = license.url {
                Link(destination: url) {
                    Label("About the \(license.name) License", systemImage: "doc.text")
                }
            }
        } label: {
            Text(line)
                .font(.footnote)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassSurface(.regular, in: Capsule())
                // A capsule of footnote text is shorter than a finger: the
                // target grows to the minimum and the glass keeps its size.
                .minimumTapTarget()
        }
        // Over a photograph whatever the device is set to.
        .environment(\.colorScheme, .dark)
        .accessibilityLabel(line)
        .accessibilityHint("Shows where this photo comes from and its license")
        .accessibilityIdentifier("photo-license-credit")
    }

    private var line: String { Self.line(author: author, license: license) }

    /// The credit in words — also what the maker's photo pins are called to
    /// VoiceOver, since it is the one thing about the picture this app knows.
    ///
    /// `nonisolated` because the exports that carry a copy out of the app
    /// write it off the main actor — see ``CommonsPhotoCredit/notice``.
    nonisolated static func line(author: String?, license: HikePhotoLicense) -> String {
        guard let author else { return String(localized: "Photo · \(license.name)") }
        return String(localized: "Photo by \(author) · \(license.name)")
    }
}
