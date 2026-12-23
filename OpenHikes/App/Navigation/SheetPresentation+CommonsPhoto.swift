//
//  SheetPresentation+CommonsPhoto.swift
//  OpenHikes
//
//  Opening a Wikimedia Commons photograph the *Community* tab found — see
//  ``CommonsPhotoView`` — or a group of them too close together to draw apart
//  — see ``CommonsPhotoGroupView``. Split from the presentation for length.
//

import Foundation

extension SheetPresentation {
    /// Opens a photograph's screen on a shared hike's preview's terms: see
    /// ``showCommunityPreview(_:)``.
    func showCommonsPhoto(_ photo: CommonsPhoto) {
        showCommunityPreview(.commonsPhoto(photo))
    }

    /// Opens a group's grid, on the same terms. The grid appends a photograph
    /// opened from it itself: see `MapSheet+CommonsPhotos.swift`.
    func showCommonsPhotos(_ photos: [CommonsPhoto]) {
        showCommunityPreview(.commonsPhotos(photos))
    }
}
