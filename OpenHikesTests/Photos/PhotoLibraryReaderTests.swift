//
//  PhotoLibraryReaderTests.swift
//  OpenHikesTests
//
//  The one distinction the app acts on in PhotoKit's answer about access. The
//  rest of ``PhotosLibraryReader`` that is this app's own reasoning is in
//  `PhotosLibraryReaderAuthorizationTests`, `PhotosLibraryReaderTests`,
//  `LimitedLibraryPresenterTests` and `ResumeOnceTests`.
//
//  Deliberately not covered, because a test would assert nothing:
//  `requestAccess()` prompts, `assets(takenIn:)` needs a populated library and
//  `PHAsset` has no initialiser, the two `PHImageManager` request bodies need a
//  real asset, and the body of `presentLimitedLibraryPicker` puts system UI on
//  screen and would never call its completion handler here — the `await` would
//  hang, not fail.
//

import Foundation
@testable import OpenHikes
import Photos
import Testing

@Suite("Photo library access")
struct PhotoLibraryAccessTests {
    /// The whole point of the type: four PhotoKit answers, one question. A
    /// case added to ``PhotoLibraryAccess`` without a row here still compiles,
    /// which is why the list is written out rather than derived.
    @Test(
        "only the two answers that can see a photograph allow a read",
        arguments: [
            (PhotoLibraryAccess.granted, true),
            (PhotoLibraryAccess.limited, true),
            (PhotoLibraryAccess.denied, false),
            (PhotoLibraryAccess.restricted, false),
        ]
    )
    func allowsReadingIsTrueOnlyWhereAPhotographIsVisible(
        access: PhotoLibraryAccess,
        allowsReading: Bool
    ) {
        #expect(access.allowsReading == allowsReading)
    }
}
