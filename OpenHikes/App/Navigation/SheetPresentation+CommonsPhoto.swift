//
//  SheetPresentation+CommonsPhoto.swift
//  OpenHikes
//
//  Opening a Wikimedia Commons photograph the *Community* tab found, or a
//  group of them too close together to draw apart.
//

import Foundation

extension SheetPresentation {
    /// Opens a photograph's screen, on ``showCommunityPreview(_:)``'s terms.
    func showCommonsPhoto(_ photo: CommonsPhoto) {
        showCommunityPreview(.commonsPhoto(photo))
    }

    /// Opens a group's grid, on the same terms.
    func showCommonsPhotos(_ photos: [CommonsPhoto]) {
        showCommunityPreview(.commonsPhotos(photos))
    }
}
