//
//  PhotoGalleryCaption.swift
//  OpenHikes
//
//  What the foot of a full-screen photograph says: where it comes from, and
//  under that whose it is or which hike it belongs to.
//
//  Apple Maps says who supplied a photograph and, under it, the place it is
//  of. The same two lines answer for every photograph here, and for one from
//  Wikimedia Commons they are owed: its licence asks for the author, the
//  licence with a link to it, and a link to where the picture came from,
//  wherever it is shown. Both links are at the foot in words of their own, so
//  neither is behind a menu. See ``HikePhotoLicense``.
//

import Foundation
import OpenHikesData

nonisolated struct PhotoGalleryCaption: Equatable, Sendable {
    /// Words that lead somewhere.
    struct Link: Equatable, Sendable {
        let words: String
        let url: URL
    }

    /// Whose photograph the caption is about.
    enum Kind: Equatable, Sendable {
        case commons
        /// Somebody else's, named.
        case credited
        /// The hiker's own, by when it was taken.
        case own
    }

    var kind: Kind
    var headline: String
    /// Where a photograph that is somebody else's came from, and the words of
    /// the headline that name it.
    var sourceLink: Link?
    /// The second line, or `nil` where there is nothing more to say.
    var detail: String?
    /// The licence by name, where it has a page to link to. One with none, the
    /// public domain, is named in the detail instead.
    var licenseLink: Link?

    /// A photograph from Wikimedia Commons, whichever gallery it is in.
    static func commons(author: String?, license: HikePhotoLicense) -> Self {
        let source = String(localized: "From Wikimedia Commons")
        let name = word(String(localized: "Wikimedia Commons"), in: source)
        return Self(
            kind: .commons,
            headline: source,
            sourceLink: Link(words: name, url: license.sourceURL),
            detail: license.url == nil
                ? PhotoLicenseCredit.line(author: author, license: license)
                : author.map { String(localized: "Photo by \($0)") },
            licenseLink: license.url.map { Link(words: license.name, url: $0) }
        )
    }

    /// One of the photographs of a hike in the library.
    ///
    /// Somebody else's is named, because saving a shared trail is the point at
    /// which its pictures stop sitting under the name of whoever took them:
    /// see ``HikePhoto/importedAuthorName``.
    static func photo(_ photo: HikePhoto, of hikeTitle: String) -> Self {
        if let license = photo.license {
            return commons(author: photo.importedAuthorName, license: license)
        }
        if let name = photo.importedAuthorName, !name.isEmpty {
            return credited(to: name, under: hikeTitle)
        }
        return Self(kind: .own, headline: HikeFormat.timestamp(photo.capturedAt), detail: hikeTitle)
    }

    /// One of a shared hike's photographs, credited to whoever contributed it,
    /// or to the hike's own author.
    ///
    /// - Parameter listing: The hike, or `nil` for a photograph that belongs
    ///   to none.
    static func photo(_ photo: CommunityGalleryPhoto, of listing: CommunityListing?) -> Self? {
        if let commons = photo.commons {
            return Self.commons(author: commons.author, license: commons.license)
        }
        let title = listing?.title ?? ""
        // A contributor who gave no name stays unnamed, rather than have
        // their picture credited to the hike's author, who did not take it.
        let name = photo.contribution.map { $0.credit ?? "" } ?? listing?.authorName ?? ""
        if !name.isEmpty { return credited(to: name, under: title) }
        return title.isEmpty ? nil : Self(kind: .credited, headline: title)
    }

    private static func credited(to name: String, under title: String) -> Self {
        Self(
            kind: .credited,
            headline: String(localized: "Photo by \(name)"),
            detail: title.isEmpty ? nil : title
        )
    }

    /// `name` as `line` spells it, to the end of the word it finishes in: some
    /// languages put an ending on it, and Croatian's *Wikimedia Commonsa* is
    /// one link rather than a link and a letter.
    static func word(_ name: String, in line: String) -> String {
        guard let found = line.range(of: name) else { return line }
        let end = line[found.upperBound...].firstIndex(where: \.isWhitespace) ?? line.endIndex
        return String(line[found.lowerBound..<end])
    }
}
