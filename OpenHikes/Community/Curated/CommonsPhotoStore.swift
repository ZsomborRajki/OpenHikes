//
//  CommonsPhotoStore.swift
//  OpenHikes
//
//  What Wikimedia Commons said about each geotagged file this device has asked
//  about, one file a page. A page this app may not show is kept too, without
//  its details, or every search would ask about it again.
//
//  The pictures are not kept, because they are where the bytes are: about 220
//  KB each, against a few hundred bytes for a page.
//

import CoreLocation
import Foundation

nonisolated struct CommonsPage: Codable, Equatable, Sendable {
    var pageID: Int
    var latitude: Double
    var longitude: Double
    /// `nil` for a page this app may not show.
    var file: CommonsFile?

    init(_ candidate: CommonsPhotoCandidate, file: CommonsFile?) {
        pageID = candidate.pageID
        latitude = candidate.latitude
        longitude = candidate.longitude
        self.file = file
    }

    var candidate: CommonsPhotoCandidate {
        CommonsPhotoCandidate(pageID: pageID, latitude: latitude, longitude: longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

nonisolated struct CommonsPhotoStore: Sendable {
    /// The last forty searches or so, at fifty pages each: about a megabyte.
    static let maximumFiles = 2000

    static func defaultDirectory() -> URL? {
        OverpassCache.folder("CommonsPhotos")
    }

    private let files: OverpassFileStore<CommonsPage>

    init(directory: URL, clock: @escaping @Sendable () -> Date = { Date() }) {
        files = OverpassFileStore(directory: directory, maximumFiles: Self.maximumFiles, clock: clock)
    }
}

nonisolated extension CommonsPhotoStore {
    func page(_ pageID: Int) -> CommonsPage? {
        files.value(named: Self.fileName(for: pageID))
    }

    func save(_ pages: [CommonsPage]) {
        files.save(pages.map { (name: Self.fileName(for: $0.pageID), value: $0) })
    }

    /// Stored pages whose camera stood within `area`, nearest its middle first:
    /// what a geosearch that failed falls back to. Nothing records which areas
    /// were asked, so these are the pages this device has seen and never all of
    /// Commons'.
    func pages(near area: CommunitySearchArea, limit: Int) -> [CommonsPage] {
        files.values(near: area, limit: limit, at: \.coordinate)
    }

    private static func fileName(for pageID: Int) -> String {
        "page-\(pageID)"
    }
}
