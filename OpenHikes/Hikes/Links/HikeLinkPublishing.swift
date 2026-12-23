//
//  HikeLinkPublishing.swift
//  OpenHikes
//
//  Where a link's document is put, and taken away, and the link's own id and
//  address. Nothing but the app may reach a database strangers read, so a
//  launch that runs tests gets no publisher
//  (``OpenHikesModel/makeHikeLinkPublisher()``).
//

import Foundation
import Security

/// Off the main actor by contract: every call is a network round trip.
nonisolated protocol HikeLinkPublishing: Sendable {
    /// Whether this phone may save a link. Asked before a link is named, so
    /// that nothing stands between a row being written and its save starting,
    /// which is what bounds when the save can land.
    @concurrent
    func checkAccount() async throws(HikeLinkFailure)

    /// A record already under `linkID` reads as saved: the name is random, and
    /// nobody else picks from the same space. So a save whose answer was lost
    /// can be sent again.
    @concurrent
    func publish(_ document: Data, as linkID: String) async throws(HikeLinkFailure)

    @concurrent
    func exists(_ linkID: String) async throws(HikeLinkFailure) -> Bool

    /// Says which are gone. A record that was already gone is gone.
    @concurrent
    func withdraw(_ linkIDs: [String]) async -> HikeLinkWithdrawal
}

/// The names whose records are gone, and why the rest are not.
nonisolated struct HikeLinkWithdrawal: Equatable, Sendable {
    var gone: Set<String> = []
    /// `nil` when every record named is gone.
    var failure: HikeLinkFailure?
}

/// Deletes in batches a single CloudKit request takes, halving one the server
/// says is too large, so that no number of links can make it impossible to stop
/// them.
nonisolated enum HikeLinkBatches {
    enum Refusal: Error, Equatable {
        case failed(HikeLinkFailure)
        /// The server's limit on one request: try smaller.
        case tooMany
    }

    /// Half CloudKit's documented 400 items a request.
    static let largest = 200

    /// Stops at the first batch that fails other than for its size, keeping
    /// what the batches before it took away.
    static func withdraw(
        _ linkIDs: [String],
        largest: Int = largest,
        delete: ([String]) async throws(Refusal) -> HikeLinkWithdrawal
    ) async -> HikeLinkWithdrawal {
        var result = HikeLinkWithdrawal()
        var batches = stride(from: 0, to: linkIDs.count, by: max(1, largest)).map { start in
            Array(linkIDs[start..<min(start + max(1, largest), linkIDs.count)])
        }
        while !batches.isEmpty {
            let batch = batches.removeFirst()
            do throws(Refusal) {
                let done = try await delete(batch)
                result.gone.formUnion(done.gone)
                if let failure = done.failure {
                    result.failure = failure
                    return result
                }
            } catch {
                switch error {
                case .tooMany where batch.count > 1:
                    let half = batch.count / 2
                    batches.insert(contentsOf: [Array(batch[..<half]), Array(batch[half...])], at: 0)
                case .tooMany:
                    result.failure = .unavailable
                    return result
                case .failed(let failure):
                    result.failure = failure
                    return result
                }
            }
        }
        return result
    }
}

/// Why a link could not be made or stopped, in the words the hiker reads.
nonisolated enum HikeLinkFailure: LocalizedError, Equatable, Sendable {
    /// The line has fewer than two points.
    case nothingToShare
    /// No Apple Account on the phone, or one that may not use iCloud.
    case notSignedIn
    /// A stop deleted every record, but a link may still be on its way, and its
    /// name is kept to be stopped again.
    case stillSaving
    /// Anything else. Logged where it happened.
    case unavailable
    /// The network, or iCloud asking for a moment.
    case unreachable

    var errorDescription: String? {
        switch self {
        case .nothingToShare: String(localized: "This hike has no route to share.")
        case .notSignedIn: String(localized: "Sharing a hike needs an Apple Account.")
        case .stillSaving: String(localized: "Not every link is stopped yet.")
        case .unreachable: String(localized: "Couldn’t reach iCloud.")
        case .unavailable: String(localized: "Something went wrong.")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .nothingToShare: String(localized: "Record or import a route first.")
        case .notSignedIn: String(localized: "Sign in to iCloud in Settings, then try again.")
        case .stillSaving: String(localized: "A link to this hike may still be on its way. Try again in a few minutes.")
        case .unreachable: String(localized: "Check your connection and try again.")
        case .unavailable: String(localized: "Try again in a moment.")
        }
    }
}

nonisolated enum HikeLink {
    /// Where openhikes.app reads a link: the site's root, then the id.
    static let site = "https://openhikes.app/"
    /// With 62 symbols a place, about 131 bits.
    static let idLength = 22
    /// The reader takes nothing else.
    static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8)

    static func url(for id: String) -> URL? {
        URL(string: site + id)
    }

    /// A new id, from the system's cryptographic source.
    ///
    /// The id is all that keeps a link private: the record type has no index,
    /// so a stranger finds one only by guessing its name. So it is never
    /// derived from anything, and never from a generator a seed could
    /// reproduce.
    ///
    /// A byte is kept only below 248, the largest multiple of 62 a byte holds,
    /// so every symbol is equally likely.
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
}
