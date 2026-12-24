//
//  TrailPlaceCard.swift
//  OpenHikes
//
//  What the maker's place card says: its title, subtitle and verb for a
//  selection, OpenStreetMap's facts in the hiker's words, and a coordinate as
//  Apple Maps writes and links it. `TrailPlaceSheet.swift` draws it.
//
//  A file of its own so that the coverage floor measures it: the sheet is on
//  `Scripts/coverage-exclusions.txt`.
//

import Algorithms
import CoreLocation
import OpenHikesData
import OpenHikesShared
import SwiftUI

/// What the card says about the selection, resolved against the drawing as it
/// is now. `nil` for something that has gone, which closes the card.
struct TrailPlaceCard: Equatable {
    enum Primary: Equatable {
        /// - Parameter onLineWithin: how near a leg the spot has to stand to be
        ///   on it. `nil` for a dropped pin, whose press the map judged
        ///   (`TrailStopPlacement.swift`).
        case addStop(name: String, preferredLeg: TrailLegEnds?, onLineWithin: Double? = nil)
        case removeStop(UUID)
    }

    var title: String
    var subtitle: String?
    /// The two for VoiceOver, with units in words. `nil` where that is what is
    /// drawn.
    var spokenTitle: String?
    var spokenSubtitle: String?
    var systemImage: String
    var tint: Color
    var latitude: Double
    var longitude: Double
    var facts: [TrailPlaceFact] = []
    var openStreetMapURL: URL?
    /// The Wikidata item the place links to (``WikidataPlaceSection``).
    var wikidataItem: String?
    var primary: Primary
    /// The place's id when *Remove* takes it off the trail, or `nil` for the
    /// dropped pin.
    var removablePlace: UUID?
    /// Whether *Add Stop* also takes the pin away, because it has become the
    /// stop.
    var isDroppedPin = false
    /// The Commons photograph this card is about, or `nil` for every other
    /// card.
    var photo: CommonsPhoto?
    /// Where *Add Stop* would put this spot
    /// (``TrailDraft/placementHint(for:)``), or `nil` for a stop's own card and
    /// for a spot going into an open field.
    var placementHint: String?
    /// Whether *Close Loop* is offered: first, on a spot beside the start of a
    /// route that has not come back, and beside *Remove Stop* on the start's
    /// own card.
    var offersClosingLoop = false
    /// The line the map draws dashed while this card is up: the leg *Add Stop*
    /// would draw, or the way back *Close Loop* would.
    var previewLine: [RouteCoordinate] = []

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// - Parameter photos: what *Search this area* has found, which a
    ///   photograph's card is resolved against (``TrailDraftPhotos``).
    @MainActor
    init?(
        _ selection: TrailDraftSelection,
        in draft: TrailDraft,
        droppedPin: TrailDraftDroppedPinSpot?,
        photos: [CommonsPhoto] = []
    ) {
        switch selection {
        case .droppedPin:
            guard let spot = droppedPin else { return nil }
            isDroppedPin = true
            // A label's own name when the pin went down on one
            // (`MapTrailDraftFeatures.swift`).
            title = spot.name.isEmpty ? String(localized: "Dropped Pin") : spot.name
            systemImage = "mappin"
            tint = .red
            latitude = spot.latitude
            longitude = spot.longitude
            // A named pin's stop keeps that name. An unnamed one is named when
            // it becomes a stop.
            primary = .addStop(name: spot.name, preferredLeg: spot.leg)
        case .place(let id):
            guard let row = draft.placeRows.first(where: { $0.id == id }) else { return nil }
            let place = row.place
            title = place.displayName
            let kind = place.name.isEmpty ? nil : place.symbol?.label
            let along = row.anchor?.distanceAlongRouteMeters
            subtitle = Self.subtitle(kind: kind, distance: along)
            spokenSubtitle = Self.subtitle(kind: kind, distance: along, isSpoken: true)
            systemImage = place.systemImageName
            tint = place.tint
            latitude = place.latitude
            longitude = place.longitude
            facts = place.osm?.facts ?? []
            openStreetMapURL = place.osm?.url
            wikidataItem = place.osm?.wikidata
            primary = .addStop(name: place.displayName, preferredLeg: nil, onLineWithin: TrailDraft.onLineMeters)
            removablePlace = id
        case .stop(let id):
            guard let index = draft.waypoints.firstIndex(where: { $0.id == id }) else { return nil }
            let waypoint = draft.waypoints[index]
            let role = draft.role(ofWaypointAt: index)
            let along = draft.distanceAlongLine(toWaypointAt: index)
            title = TrailStopLine.heading(of: waypoint, as: role)
            spokenTitle = TrailStopLine.spokenHeading(of: waypoint, as: role)
            // What its row says, and the number its row's dot carries, because
            // a card draws no dot.
            subtitle = TrailStopLine.detail(of: waypoint, as: role, along: along, saysStopNumber: true)
            spokenSubtitle = TrailStopLine.spokenDetail(of: waypoint, as: role, along: along)
            systemImage = role.systemImageName
            tint = .accentColor
            latitude = waypoint.latitude
            longitude = waypoint.longitude
            primary = .removeStop(id)
        case .photo(let url):
            guard let found = photos.first(where: { $0.fileURL == url }),
                  let camera = found.pin.coordinate
            else { return nil }
            photo = found
            title = String(localized: "Photo")
            subtitle = [
                String(localized: "Taken \(found.pin.capturedAt.formatted(date: .abbreviated, time: .omitted))"),
                String(localized: "Wikimedia Commons"),
            ].joined(separator: " · ")
            systemImage = "photo"
            tint = .purple
            // Where the camera stood, which is the spot a hiker walks to for
            // the view.
            latitude = camera.latitude
            longitude = camera.longitude
            // Unnamed, because a Commons file name is a camera's `IMG_2041` as
            // often as a place.
            primary = .addStop(name: "", preferredLeg: nil, onLineWithin: TrailDraft.onLineMeters)
        }
        promise(in: draft)
    }

    /// Works out what the card promises before its button is pressed, and the
    /// line the map draws for it.
    @MainActor
    private mutating func promise(in draft: TrailDraft) {
        switch primary {
        case .removeStop(let id):
            guard draft.waypoints.first?.id == id, draft.offersReturnToStart else { return }
            offersClosingLoop = true
            previewLine = Self.line(draft.returnPreviewCoordinates)
        case let .addStop(_, ends, reach):
            // A leg that has gone since the pin went down is no leg.
            let leg = ends.flatMap { ends in draft.legs.firstIndex { $0.ends == ends } }
            let placement = draft.placement(ofStopAt: coordinate, preferringLeg: leg, onLineWithin: reach)
            let hint = draft.placementHint(for: placement)
            guard draft.closesLoop(at: coordinate) else {
                placementHint = hint
                previewLine = Self.line(draft.previewCoordinates(for: placement, ofStopAt: coordinate))
                return
            }
            // *Close Loop* leads here, so the dashed line is its way back. The
            // hint names *Add Stop*, or under two buttons it would be read as
            // the first one's.
            offersClosingLoop = true
            placementHint = hint.map { String(localized: "Add Stop: \($0)") }
            previewLine = Self.line(draft.returnPreviewCoordinates)
        }
    }

    private static func line(_ coordinates: [CLLocationCoordinate2D]) -> [RouteCoordinate] {
        coordinates.map(RouteCoordinate.init)
    }

    /// What a place says under its name: its kind, and how far along the route
    /// it is met.
    nonisolated static func subtitle(kind: String?, distance: Double?, isSpoken: Bool = false) -> String? {
        let along = distance.map { meters in
            let length = isSpoken ? HikeFormat.spokenLength(meters) : HikeFormat.length(meters)
            return String(localized: "\(length) along the route")
        }
        let parts = [kind, along].compacted()
        return parts.isEmpty ? nil : parts.joined(separator: isSpoken ? ", " : " · ")
    }
}

extension TrailPlaceFact.Kind {
    var label: String {
        switch self {
        case .access: String(localized: "Access")
        case .capacity: String(localized: "Capacity")
        case .description: String(localized: "Description")
        case .drinkingWater: String(localized: "Drinking Water")
        case .elevation: String(localized: "Elevation")
        case .fee: String(localized: "Fee")
        case .openingHours: String(localized: "Hours")
        case .operatorName: String(localized: "Operator")
        case .phone: String(localized: "Phone")
        case .website: String(localized: "Website")
        }
    }
}

extension TrailPlaceFact {
    /// The value in the hiker's words and units: an elevation in their unit,
    /// OpenStreetMap's `yes` and `no` as words, anything else as written.
    var displayValue: String {
        switch kind {
        case .elevation:
            return elevationMeters.map { HikeFormat.elevation($0) } ?? value
        case .drinkingWater, .fee:
            switch value.lowercased() {
            case "yes": return String(localized: "Yes")
            case "no": return String(localized: "No")
            default: return value
            }
        default:
            return value
        }
    }

    /// ``displayValue`` as VoiceOver is given it, or `nil` where that is the same.
    var spokenValue: String? { elevationMeters.map { HikeFormat.spokenElevation($0) } }

    /// An elevation as a number, or `nil` for one that was tagged as anything else.
    private var elevationMeters: Double? {
        guard kind == .elevation else { return nil }
        return Double(value.replacingOccurrences(of: " m", with: ""))
    }
}

/// How a coordinate is written on the card and in what is shared.
enum TrailPlaceCoordinates {
    /// As Apple Maps writes one: "47.55412° N, 12.97310° E".
    static func text(_ coordinate: CLLocationCoordinate2D) -> String {
        let latitude = abs(coordinate.latitude).formatted(.number.precision(.fractionLength(5)))
        let longitude = abs(coordinate.longitude).formatted(.number.precision(.fractionLength(5)))
        let north = coordinate.latitude >= 0 ? String(localized: "N") : String(localized: "S")
        let east = coordinate.longitude >= 0 ? String(localized: "E") : String(localized: "W")
        return "\(latitude)° \(north), \(longitude)° \(east)"
    }

    /// An Apple Maps link to the spot, which opens in Maps on any Apple device
    /// and in a browser anywhere else.
    static func mapsURL(_ coordinate: CLLocationCoordinate2D, named name: String) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "maps.apple.com"
        components.path = "/"
        components.queryItems = [
            URLQueryItem(name: "ll", value: "\(coordinate.latitude),\(coordinate.longitude)"),
            URLQueryItem(name: "q", value: name),
        ]
        return components.url ?? URL(filePath: "/")
    }
}
