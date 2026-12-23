//
//  CommunityOrigin.swift
//  OpenHikes
//
//  Where a hike in the community list came from, and the facts that exist only
//  for that kind of source.
//
//  A sum type and not a flag, so that a curated route cannot have an author or
//  a submission. An empty string in their place would mean something: blocking
//  on one would hide every *other* listing without an author, and a fetch by
//  one would ask for a record nobody chose. So what needs an author or a
//  record, *Block* and *Report* included, is absent on a curated route.
//

import Foundation

/// Where a hike in the community list came from.
nonisolated enum CommunityOrigin: Hashable, Sendable {
    /// A waymarked route OpenStreetMap already had. Nobody published it, so
    /// OpenStreetMap's contributors are credited instead.
    ///
    /// - Parameters:
    ///   - relationID: The OSM relation's own id, which the listing's identity
    ///     is built from (``CommunityIdentity``).
    ///   - facts: What OpenStreetMap says about the route besides its line.
    case openStreetMap(relationID: Int64, facts: CuratedTrailFacts)

    /// A hike somebody published and a reviewer approved.
    ///
    /// - Parameters:
    ///   - submissionID: The `CommunityHikeSubmission` record name, which is
    ///     what the route and the photographs are fetched by.
    ///   - authorID: The creator CloudKit stamped on that submission, which a
    ///     block is keyed on. Never shown.
    case published(submissionID: String, authorID: String)
}

nonisolated extension CommunityOrigin {
    /// Who may be blocked over a hike from this source, or `nil` when nobody
    /// published it.
    var blockableAuthorID: String? {
        switch self {
        case .published(_, let authorID): authorID
        case .openStreetMap: nil
        }
    }

    /// The submission behind a hike from this source, or `nil` when there is
    /// not one.
    var submissionID: String? {
        switch self {
        case .published(let submissionID, _): submissionID
        case .openStreetMap: nil
        }
    }

    /// Whether this came from OpenStreetMap, for the places that only *say*
    /// which kind of row this is.
    var isCurated: Bool {
        switch self {
        case .published: false
        case .openStreetMap: true
        }
    }

    /// The OSM relation behind this hike, or `nil` when a person published it.
    var relationID: Int64? {
        switch self {
        case .published: nil
        case .openStreetMap(let relationID, _): relationID
        }
    }

    /// What OpenStreetMap says about this route, or `nil` when a person
    /// published it.
    var curatedFacts: CuratedTrailFacts? {
        switch self {
        case .published: nil
        case .openStreetMap(_, let facts): facts
        }
    }
}

/// How a listing's identity is spelled, whichever source it came from. One
/// namespace, because ``Hike/importedFromListingID`` holds both.
nonisolated enum CommunityIdentity {
    /// What a curated route's identity begins with.
    ///
    /// No name a publication writes can collide with it: a listing's record
    /// name is a UUID, or one behind a prefix of this app's
    /// (``CommunitySchema/Listing/recordName(forSubmission:)``). One typed by
    /// hand in the Console could, so ``CommunityListing/init(record:)`` refuses
    /// a record that carries this prefix.
    static let curatedPrefix = "osm:r/"

    /// The identity of the curated route published from `relationID`.
    static func curated(relationID: Int64) -> String {
        "\(curatedPrefix)\(relationID)"
    }

    /// The OSM relation `id` names, or `nil` when it names something else.
    /// ``MergedCommunityTransport`` routes by it, so that a curated id never
    /// reaches CloudKit and a record name never reaches Overpass.
    static func relationID(of id: String) -> Int64? {
        guard id.hasPrefix(curatedPrefix) else { return nil }
        return Int64(id.dropFirst(curatedPrefix.count))
    }

    /// Whether `id` names a curated route.
    static func isCurated(_ id: String) -> Bool {
        relationID(of: id) != nil
    }
}
