//
//  SeededPhotoRequestTests.swift
//  OpenHikesTests
//
//  What a UI-testing launch's arguments ask of the photographs it seeds — see
//  ``SeededPhotoRequest``.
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

    private static func request(_ arguments: [String]) -> SeededPhotoRequest {
        AppLaunchEnvironment.Configuration(arguments: arguments).seededPhotos
    }

    @Test("a request reads how many, and what is out of the ordinary about them")
    func readsTheRequest() {
        let request = Self.request(["--ui-testing"] + Self.arguments)

        #expect(request == SeededPhotoRequest(count: 3, lastFile: .unreadable, placeCount: 1))
    }

    @Test("a launch that is not a UI test asks for nothing")
    func staysOffOnANormalLaunch() {
        #expect(Self.request(Self.arguments) == SeededPhotoRequest())
    }

    @Test("a file state nobody knows is no state, rather than a photograph nothing can draw")
    func refusesAnUnknownFileState() {
        let request = Self.request(["--ui-testing", "--ui-test-seed-photos=1", "--ui-test-last-photo-file=torn"])

        #expect(request == SeededPhotoRequest(count: 1))
    }
}
