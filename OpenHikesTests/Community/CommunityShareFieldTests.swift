//
//  CommunityShareFieldTests.swift
//  OpenHikesTests
//
//  When a field of the share form is the hiker's, and when it is still the
//  hike's. `CommunityShareFormTests` has the form around it.
//

@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Community share field")
struct CommunityShareFieldTests {
    private static let name = "Pilis Ridge"

    private var field = CommunityShareField(name)

    @Test("an untouched field takes the hike's new text, and only new text")
    func followsTheHike() throws {
        #expect(field.following(Self.name) == nil)

        let followed = try #require(field.following("Renamed elsewhere"))
        #expect(followed.text == "Renamed elsewhere")
        #expect(!followed.isChanged)
    }

    @Test("a changed field stays the hiker's, an emptied one too", arguments: ["Pilis with Anna", "", "  "])
    mutating func keepsAChange(text: String) {
        field.text = text

        #expect(field.isChanged)
        #expect(field.following("Renamed elsewhere") == nil)
    }

    @Test("the space the keyboard leaves after a word is no change")
    mutating func ignoresWhatIsNeverStored() {
        field.text = Self.name + " "

        #expect(!field.isChanged)
        #expect(field.following(Self.name) == nil, "the space stays while the hike says the same")
        #expect(field.following("Renamed elsewhere")?.text == "Renamed elsewhere")
    }

    @Test("a text longer than a hike may hold is no change until it is shortened")
    func anOverlongText() {
        let limit = TextBound.title.characters
        var overlong = CommunityShareField(String(repeating: "a", count: limit + 1))
        #expect(!overlong.isChanged)

        overlong.text.removeLast()
        #expect(overlong.isChanged, "what the hike would hold of either is the same")
    }

    @Test("typing the old text back is no change, unless the hike has the new one")
    mutating func typingBack() {
        field.text = "Pilis with Anna"
        field.text = Self.name
        #expect(!field.isChanged)

        field.text = "Pilis with Anna"
        field.wasCommitted()
        field.text = Self.name
        #expect(field.isChanged, "the hike says the name typed in between")
        #expect(field.following("Renamed elsewhere") == nil)
    }

    @Test("a field the hiker has not changed still follows the hike after a share wrote it there")
    mutating func anUnchangedFieldStaysTheHikes() {
        field.wasCommitted()

        #expect(!field.isChanged)
        #expect(field.following("Renamed elsewhere")?.text == "Renamed elsewhere")
    }
}
