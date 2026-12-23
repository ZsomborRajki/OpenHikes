import CoreLocation
import Foundation
import MapKit
import OpenHikesData
import OpenHikesShared

/// One instance per mode; ordered endpoints never share an answer with another
/// mode or with the reverse journey. Only settled answers enter the bounded cache.
actor DirectionsTrailLegRouter: TrailLegRouting {
    /// One route Apple Maps offered: its line and its own time estimate.
    struct Answer: Equatable, Sendable {
        var coordinates: [RouteCoordinate]
        var travelTime: TimeInterval?
    }

    /// Apple's routes between the two ends, best first. Empty for none.
    typealias Calculate = @Sendable (TrailLegEnds, TrailTravelMode) async throws -> [Answer]

    private let mode: TrailTravelMode
    private let calculate: Calculate
    private var cache = TrailLegAnswerCache<TrailLegRoute>()

    init(mode: TrailTravelMode, calculate: @escaping Calculate = DirectionsTrailLegRouter.calculate) {
        precondition(mode != .hiking)
        self.mode = mode
        self.calculate = calculate
    }

    func route(_ ends: TrailLegEnds) async -> TrailLegRoute? {
        guard !Task.isCancelled else { return nil }
        if let cached = cache[ends] { return cached }
        do {
            let answers = try await calculate(ends, mode)
            try Task.checkCancellation()
            let result = Self.route(along: ends, answers: answers)
            cache.store(result, for: ends)
            return result
        } catch {
            if Task.isCancelled || error is CancellationError
                || (error as? URLError)?.code == .cancelled { return nil }
            // *No route* is cached, but MapKit can say the same of a request
            // the network failed. Cached, that would outlast the lost signal
            // with no *Try Again* to offer, so the network is asked about
            // first.
            if let mapError = error as? MKError,
               mapError.code == .directionsNotFound || mapError.code == .placemarkNotFound,
               !TrailDirectionsFailure.hasNetworkCause(error) {
                let result = TrailLegRoute.straight(along: ends, .unmapped(.noDirections))
                cache.store(result, for: ends)
                return result
            }
            return .straight(along: ends, .directionsUnavailable(TrailDirectionsFailure(error)))
        }
    }

    /// How far from the stop Apple's route may begin or end before the leg says
    /// so. MapKit can stop at a road entrance, and a long connector nobody
    /// checked is not a routed one.
    ///
    /// The hiking router's snap radius, because Apple starts on the nearest
    /// road or path: at ten metres nearly every walking and cycling leg wore
    /// the warning.
    static let endpointToleranceMeters = OverpassTrailLegRouter.snapRadiusMeters

    /// The first usable answer drawn, the rest offered as alternatives. Every
    /// shape runs from stop to stop, connectors included.
    private static func route(along ends: TrailLegEnds, answers: [Answer]) -> TrailLegRoute {
        let usable = answers.filter { answer in
            answer.coordinates.count > 1
                && answer.coordinates.allSatisfy { point in
                    Mercator.isRepresentable(latitude: point.latitude, longitude: point.longitude)
                }
        }
        guard let best = usable.first,
              let first = best.coordinates.first, let last = best.coordinates.last else {
            return .straight(along: ends, .unmapped(.noDirections))
        }
        let connected = distance(ends.start, first) <= endpointToleranceMeters
            && distance(last, ends.end) <= endpointToleranceMeters
        let paths = usable.map { path(along: ends, $0) }
        return TrailLegRoute(
            coordinates: paths[0].coordinates,
            distanceMeters: paths[0].distanceMeters,
            snap: connected ? .snapped : .unmapped(.endpointOffNetwork),
            travelTime: paths[0].travelTime,
            alternatives: Array(paths.dropFirst())
        )
    }

    private static func path(along ends: TrailLegEnds, _ answer: Answer) -> TrailLegPath {
        let shape = [ends.start] + answer.coordinates + [ends.end]
        return TrailLegPath(coordinates: shape, distanceMeters: shape.lengthMeters, travelTime: answer.travelTime)
    }

    private static func distance(_ from: RouteCoordinate, _ to: RouteCoordinate) -> Double {
        RouteGeometry.distanceMeters(from: from.clCoordinate, to: to.clCoordinate)
    }
}

nonisolated extension DirectionsTrailLegRouter {
    /// `MKDirections.cancel()` is meant to interrupt the asynchronous request,
    /// so the cancellation handler may reach the same object.
    private struct Handle: @unchecked Sendable {
        let directions: MKDirections
    }

    static func request(for ends: TrailLegEnds, mode: TrailTravelMode) -> MKDirections.Request {
        let request = MKDirections.Request()
        request.source = .standing(at: ends.start.clCoordinate)
        request.destination = .standing(at: ends.end.clCoordinate)
        request.requestsAlternateRoutes = true
        switch mode {
        case .walking: request.transportType = .walking
        case .cycling: request.transportType = .cycling
        case .driving: request.transportType = .automobile
        case .hiking: preconditionFailure("Hiking uses the trail graph")
        }
        return request
    }

    /// Apple's own limit on alternatives is three routes; this keeps the same.
    private static let maximumRoutes = 3

    @concurrent
    static func calculate(_ ends: TrailLegEnds, mode: TrailTravelMode) async throws -> [Answer] {
        try Task.checkCancellation()
        let handle = Handle(directions: MKDirections(request: request(for: ends, mode: mode)))
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let response = try await handle.directions.calculate()
            try Task.checkCancellation()
            return response.routes.prefix(maximumRoutes).map { route in
                let line = route.polyline
                var coordinates = [CLLocationCoordinate2D](
                    repeating: kCLLocationCoordinate2DInvalid, count: line.pointCount
                )
                line.getCoordinates(&coordinates, range: NSRange(location: 0, length: line.pointCount))
                return Answer(
                    coordinates: coordinates.map(RouteCoordinate.init),
                    travelTime: route.expectedTravelTime
                )
            }
        } onCancel: {
            handle.directions.cancel()
        }
    }
}

/// These messages describe Apple's directions service, never OpenStreetMap.
nonisolated enum TrailDirectionsFailure: Equatable, Sendable {
    case busy
    case offline
    case unavailable

    init(_ error: any Error) {
        if Self.isOffline(error) {
            self = .offline
        } else if (error as? MKError)?.code == .loadingThrottled {
            self = .busy
        } else {
            self = .unavailable
        }
    }

    /// Whether the phone could not reach the network at all.
    static func isOffline(_ error: any Error) -> Bool {
        let offline: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed]
        return hasNetworkCause(error) { offline.contains($0.code) }
    }

    /// Whether a network error that `matches` is behind `error`: any at all,
    /// unless told which. Through the underlying error too, because MapKit
    /// reports a lost connection as an error of its own with the network's
    /// reason underneath.
    static func hasNetworkCause(
        _ error: any Error,
        where matches: (URLError) -> Bool = { _ in true }
    ) -> Bool {
        if let network = error as? URLError, matches(network) { return true }
        guard let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? any Error else {
            return false
        }
        return hasNetworkCause(underlying, where: matches)
    }

    var text: String {
        switch self {
        case .offline: String(localized: "Connect to the internet to get Apple Maps directions.")
        case .busy: String(localized: "Apple Maps is busy. Try again later.")
        case .unavailable: String(localized: "Apple Maps directions are unavailable. Try again.")
        }
    }
}
