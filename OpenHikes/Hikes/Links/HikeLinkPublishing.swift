//
//  HikeLinkPublishing.swift
//  OpenHikes
//
//  Where a link's document is put, and taken away: the public database in the
//  app (``CloudKitHikeLinkTransport``), a stand-in in a UI scenario
//  (``SeededHikeLinkTransport``), a stub in a suite. Nothing else may reach a
//  database strangers read, so a launch that runs tests gets none — see
//  ``OpenHikesModel/makeHikeLinkPublisher()``.
//
//  Also the link itself: its id, and the address it is read at.
//

import Foundation
import Security

/// Saves and deletes the records links are read from.
///
/// Off the main actor by contract: every call is a network round trip.
nonisolated protocol HikeLinkPublishing: Sendable {
    /// Saves `document` as the record named `linkID`.
    ///
    /// A record already under that name is one this app made — the name is
    /// random, and nobody else picks from the same space — so it reads as
    /// saved, which is what lets a save whose answer was lost be sent again.
    @concurrent
    func publish(_ document: Data, as linkID: String) async throws(HikeLinkFailure)

    /// Deletes the records named `linkIDs`. A record that is already gone is
    /// not a failure: it is what was asked for.
    @concurrent
    func withdraw(_ linkIDs: [String]) async throws(HikeLinkFailure)
}

/// Why a link could not be made or stopped, in the words the hiker reads.
nonisolated enum HikeLinkFailure: LocalizedError, Equatable, Sendable {
    /// The line has fewer than two points.
    case nothingToShare
    /// No Apple Account on the phone, or one that may not use iCloud.
    case notSignedIn
    /// Anything else. Logged where it happened.
    case unavailable
    /// The network, or iCloud asking for a moment.
    case unreachable

    var errorDescription: String? {
        switch self {
        case .nothingToShare: String(localized: "This hike has no route to share.")
        case .notSignedIn: String(localized: "Sharing a hike needs an Apple Account.")
        case .unreachable: String(localized: "Couldn’t reach iCloud.")
        case .unavailable: String(localized: "Something went wrong.")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .nothingToShare: String(localized: "Record or import a route first.")
        case .notSignedIn: String(localized: "Sign in to iCloud in Settings, then try again.")
        case .unreachable: String(localized: "Check your connection and try again.")
        case .unavailable: String(localized: "Try again in a moment.")
        }
    }
}

/// A link's id and address.
nonisolated enum HikeLink {
    /// Where openhikes.app reads a link: the site's root, then the id.
    static let site = "https://openhikes.app/"
    /// What the link's field shows before the link is in it: where it will
    /// lead. Machine text, never translated.
    static let placeholder = "openhikes.app/…"
    /// How long an id is. With 62 symbols a place, about 131 bits.
    static let idLength = 22
    /// What an id is spelled in: the reader takes nothing else.
    static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8)

    /// The address a recipient opens for `id`.
    static func url(for id: String) -> URL? {
        URL(string: site + id)
    }

    /// A new id, from the system's cryptographic source.
    ///
    /// The id is all that keeps a link private: the record type has no
    /// index, so nobody can list links, and a stranger finds one only by
    /// guessing its name. So the name is never derived from anything (not
    /// the hike's id, which other records carry) and never from a
    /// pseudo-random generator a seed could reproduce.
    ///
    /// A byte is kept only below 248, the largest multiple of 62 a byte
    /// holds, so every symbol is equally likely.
    static func makeID() -> String {
        let unbiasedLimit = UInt8(alphabet.count * 4)
        var symbols: [UInt8] = []
        symbols.reserveCapacity(idLength)
        while symbols.count < idLength {
            var bytes = [UInt8](repeating: 0, count: idLength * 2)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { continue }
            for byte in bytes where byte < unbiasedLimit && symbols.count < idLength {
                symbols.append(alphabet[Int(byte) % alphabet.count])
            }
        }
        return symbols.reduce(into: "") { id, symbol in id.unicodeScalars.append(UnicodeScalar(symbol)) }
    }

    /// Whether `text` is shaped as an id is: the reader's own check.
    static func isID(_ text: String) -> Bool {
        text.utf8.count == idLength && text.utf8.allSatisfy(alphabet.contains)
    }
}
