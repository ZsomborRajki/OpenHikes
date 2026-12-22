//
//  PhotoUnavailabilityTests.swift
//  OpenHikesTests
//
//  The glyph and the spoken words of each reason a photograph cannot be drawn,
//  which the strip, the map's callout and the gallery's page all read.
//

@testable import OpenHikes
import Testing

@Suite("Photo unavailability")
struct PhotoUnavailabilityTests {
    @Test("each reason has its glyph and its words", arguments: [
        (.goneFromCommons, "photo.badge.exclamationmark", "Photo 1, no longer on Wikimedia Commons"),
        (.notDownloaded, "icloud.and.arrow.down", "Photo 1, not downloaded"),
        (.notOnThisDevice, "icloud.slash", "Photo 1, not on this device"),
        (.placeOnly, "mappin.and.ellipse", "Photo 1, place only, no photo in the file"),
        (.unreadable, "exclamationmark.triangle", "Photo 1, unavailable"),
    ] as [(PhotoUnavailability, String, String)])
    func eachReasonHasItsGlyphAndWords(reason: PhotoUnavailability, symbol: String, spoken: String) {
        #expect(reason.symbolName == symbol)
        #expect(reason.spoken(after: "Photo 1") == spoken)
    }
}
