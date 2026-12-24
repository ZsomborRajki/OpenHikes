//
//  CommonsPhotoAnnotation.swift
//  OpenHikes
//
//  A Wikimedia Commons photograph on the map, for the *Community* tab
//  (`MapCommunityCommonsPhotos.swift`) and the trail maker
//  (`MapTrailDraftPhotos.swift`). Each draws a subclass of its own, because the
//  map tells the two apart by class: a community photograph is grouped and
//  opens its own screen, and the maker's opens the maker's card.
//

import MapKit

/// One photograph, in the shape MapKit wants it. Never drawn as itself.
class CommonsPhotoAnnotation: NSObject, MKAnnotation {
    private(set) var photo: CommonsPhoto
    @objc dynamic let coordinate: CLLocationCoordinate2D
    /// Both keys, because MapKit reads them by key-value coding once a second
    /// annotation is up: see `MapAnnotationKeyCodingTests`.
    @objc let title: String? = nil
    @objc let subtitle: String? = nil

    /// `nil` for a photograph with no place to stand on the map.
    init?(photo: CommonsPhoto) {
        guard let camera = photo.pin.coordinate else { return nil }
        self.photo = photo
        coordinate = camera
        super.init()
    }

    /// Takes on `photo` where only its file is another: a search downloads a
    /// photograph again, and the file this one has is deleted by a later one.
    /// Answers whether it did.
    func update(to photo: CommonsPhoto) -> Bool {
        var downloadedAgain = self.photo
        downloadedAgain.fileURL = photo.fileURL
        guard downloadedAgain == photo else { return false }
        self.photo = photo
        return true
    }
}
