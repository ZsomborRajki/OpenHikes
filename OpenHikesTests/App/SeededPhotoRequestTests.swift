//
//  SeededPhotoRequestTests.swift
//  OpenHikesTests
//
//  What a UI-testing launch's arguments ask of the photographs it seeds — see
//  ``SeededPhotoRequest``. That none of it reaches a launch that is not one is
//  `AppLaunchEnvironmentTests`' with the rest of the arguments.
//

@testable import OpenHikes
import Testing

@Suite("Seeded photo request")
struct SeededPhotoRequestTests {
    private static let arguments = [
        "--ui-test-seed-photos=3",
        "--ui-test-last-photo-file=unreadable",
        "--ui-test-seed-place-photos=1",
    ]

    @Test("a request reads how many, and what is out of the ordinary about them")
    func readsTheRequest() {
        let request = SeededPhotoRequest(arguments: Self.arguments, isUITesting: true)

        #expect(request == SeededPhotoRequest(count: 3, lastFile: .unreadable, placeCount: 1))
    }

    @Test("a launch that is not a UI test asks for nothing")
    func staysOffOnANormalLaunch() {
        #expect(SeededPhotoRequest(arguments: Self.arguments, isUITesting: false) == SeededPhotoRequest())
    }

    @Test("a file state nobody knows is no state, rather than a photograph nothing can draw")
    func refusesAnUnknownFileState() {
        let request = SeededPhotoRequest(
            arguments: ["--ui-test-seed-photos=1", "--ui-test-last-photo-file=torn"],
            isUITesting: true
        )

        #expect(request == SeededPhotoRequest(count: 1))
    }
}
