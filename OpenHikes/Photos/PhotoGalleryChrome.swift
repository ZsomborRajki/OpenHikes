//
//  PhotoGalleryChrome.swift
//  OpenHikes
//
//  The dark screen a photograph is shown on inside a sheet: the share form's,
//  where each picture is looked at to decide whether it goes — see
//  ``CommunitySharePhotoViewer``. Every other photograph opens over the whole
//  app, in ``PhotoGallery``'s own window.
//
//  Black to the edges, a navigation bar with no background of its own, and
//  that bar told which colour scheme it is standing in. The last of those
//  three is the one that is easy to get wrong and invisible until it is. The
//  backdrop is black whatever the device is set to, so a bar left to follow
//  the system renders its title in the light scheme's label colour — black on
//  black.
//
//  The backdrop is not decoration either: the pages letterbox rather than
//  crop, so this is what the un-filled edges of a portrait shot on a landscape
//  screen become.
//

import SwiftUI

extension View {
    /// Puts this on the black, bar-less surface a photograph is looked at on.
    func photoGalleryChrome() -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            self
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        #endif
    }
}
