//
//  SeededPhotoRequest.swift
//  OpenHikes
//
//  The photographs a UI-testing launch asks for on the hike it imports: how
//  many, and what is to be out of the ordinary about them. Read from the
//  launch's arguments by ``AppLaunchEnvironment``, and carried out by
//  ``SeededPhotoFixture``.
//

import Foundation

nonisolated struct SeededPhotoRequest: Equatable, Sendable {
    /// What can be wrong with a photograph's file.
    enum File: String, Sendable {
        /// Not here, as on another device after the hike syncs.
        case missing = "missing"
        /// Here, and not a picture anything can read.
        case unreadable = "unreadable"
    }

    /// How many photos to put on the imported hike, or 0 to import it bare.
    var count = 0
    /// Leaves the gallery's metadata in place without any of its files, as it
    /// appears on another device after the hike syncs.
    var omitsFiles = false
    /// What is wrong with the last photograph's file alone, so a gallery can
    /// be swiped from a photograph that draws to one that cannot.
    var lastFile: File?
    /// How many of them, from the first, are filed under the hike's first
    /// place. The picker that files one there is a system process a test
    /// cannot drive.
    var placeCount = 0
}
