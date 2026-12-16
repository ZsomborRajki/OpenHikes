//
//  PhotoPagePositionTests.swift
//  OpenHikesTests
//
//  The page a gallery's bars describe while its scroll view names none: the
//  photograph it was opened on until a page has been named, and the last page
//  named after that, so a first swipe never reads as no photograph.
//

@testable import OpenHikes
import Testing

@Suite("Photo page position")
struct PhotoPagePositionTests {
    @Test("before the scroll view names a page, the bars describe the photograph the gallery opened on")
    func opensOnTheOpeningPhotograph() {
        let position = PhotoPagePosition<Int>()

        #expect(position.reported == nil)
        #expect(position.current(opening: 3) == 3)
    }

    @Test("the page reported is the page shown")
    func reportedPageIsShown() {
        var position = PhotoPagePosition<Int>()

        position.reported = 3
        position.reported = 4

        #expect(position.current(opening: 3) == 4)
    }

    @Test("a nil from the scroll view keeps the last page it named, not the opening one")
    func nilKeepsTheLastPageNamed() {
        var position = PhotoPagePosition<Int>()
        position.reported = 3
        position.reported = 4

        position.reported = nil

        #expect(position.reported == nil)
        #expect(position.current(opening: 3) == 4)
    }

    @Test("a page named after a nil is shown again")
    func pageAfterANilIsShown() {
        var position = PhotoPagePosition<Int>()
        position.reported = 3
        position.reported = nil

        position.reported = 5

        #expect(position.current(opening: 3) == 5)
    }
}
