//
//  HikePhotoLicense.swift
//  OpenHikesData
//
//  The open license a copy of a Wikimedia Commons photograph was shared under.
//  Every license Commons accepts asks anybody showing the picture to name who
//  took it, to name the license and link to it, and to link to where the
//  picture came from.
//
//  The author is not here: ``HikePhoto/importedAuthorName`` already says who.
//

import Foundation

/// Only a copy of a Commons photograph has one, and having one makes
/// ``HikePhoto/isOwn`` false: a picture under somebody else's license is never
/// this hiker's to publish.
nonisolated public struct HikePhotoLicense: Codable, Hashable, Sendable {
    /// As Commons spells it: "CC BY-SA 4.0", "Public domain".
    public var name: String
    /// The license's own text. A public-domain mark usually links none.
    public var url: URL?
    /// The photograph's page on Commons.
    public var sourceURL: URL
    /// The SHA-1 of the revision this copy was made from, so that a download
    /// made again is that one: a file on Commons can be overwritten under the
    /// same name, and the credit kept here describes the one the hiker saw.
    ///
    /// Optional, because a copy saved before it was kept has none in the
    /// `CD_photos` blob. That one is downloaded again only while Commons still
    /// credits the file as it does.
    public var fileSHA1: String?

    public init(name: String, url: URL?, sourceURL: URL, fileSHA1: String? = nil) {
        self.name = name
        self.url = url
        self.sourceURL = sourceURL
        self.fileSHA1 = fileSHA1
    }
}
