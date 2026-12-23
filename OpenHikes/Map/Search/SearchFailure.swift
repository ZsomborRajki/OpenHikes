//
//  SearchFailure.swift
//  OpenHikes
//
//  What the hiker is told when a place search fails.
//

import Foundation
import MapKit

/// A failed `MKLocalSearch`, in the hiker's terms and not MapKit's.
nonisolated struct SearchFailure: LocalizedError, Equatable, Sendable {
    /// The distinctions worth telling apart. Anything else is ``unavailable``,
    /// because "try again" is the only honest advice for a failure the app
    /// cannot name.
    enum Reason: Equatable, Sendable {
        /// The search worked and there is nothing there.
        case noResults
        /// There is no usable connection.
        case offline
        /// The service is busy: it asked the app to slow down
        /// (`MKError.loadingThrottled`) or failed on its own side
        /// (`MKError.serverFailure`).
        case throttled
        case unavailable
    }

    let reason: Reason

    init(reason: Reason) {
        self.reason = reason
    }

    init(underlying error: Error) {
        self.init(reason: Self.reason(for: error))
    }

    /// An `MKError` is read by its own code alone. A connection failure is
    /// recognized only where it arrives as a `URLError`.
    private static func reason(for error: Error) -> Reason {
        if let mapKitError = error as? MKError {
            switch mapKitError.code {
            case .placemarkNotFound: return .noResults
            case .serverFailure, .loadingThrottled: return .throttled
            default: break
            }
        }
        guard let urlError = error as? URLError else { return .unavailable }
        return Self.offlineURLErrorCodes.contains(urlError.code)
            ? .offline
            : .unavailable
    }

    /// The failures that mean there is no usable connection, and not a server
    /// that answered with something unhelpful.
    private static let offlineURLErrorCodes: Set<URLError.Code> = [
        .notConnectedToInternet,
        .networkConnectionLost,
        .cannotConnectToHost,
        .cannotFindHost,
        .dataNotAllowed,
        .timedOut,
    ]

    var errorDescription: String? {
        switch reason {
        case .noResults:
            String(localized: "No places matched that search.")
        case .offline:
            String(localized: "Couldn’t search for places.")
        case .throttled:
            String(localized: "Couldn’t search for places.")
        case .unavailable:
            String(localized: "Couldn’t search for places.")
        }
    }

    var recoverySuggestion: String? {
        switch reason {
        case .noResults:
            String(localized: "Try a different name, or a nearby town.")
        case .offline:
            String(localized: "You appear to be offline. Saved hikes and downloaded maps still work.")
        case .throttled:
            String(localized: "The map search service is busy. Try again in a moment.")
        case .unavailable:
            String(localized: "Try again in a moment.")
        }
    }
}
