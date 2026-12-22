//
//  HikeLinkIDTests.swift
//  OpenHikesTests
//
//  A link's id: the only thing that keeps it private, so its shape is the
//  reader's and its symbols come from the system's cryptographic source.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("A link's id")
struct HikeLinkIDTests {
    @Test("an id is 22 of the reader's symbols, and its address is openhikes.app's")
    func shape() throws {
        let id = HikeLink.makeID()
        #expect(id.count == HikeLink.idLength)
        #expect(HikeLinkIDShape.matches(id))
        #expect(try #require(HikeLink.url(for: id)).absoluteString == "https://openhikes.app/\(id)")
    }

    @Test("ids do not repeat, and use every kind of symbol")
    func spread() {
        let ids = (0..<2000).map { _ in HikeLink.makeID() }
        #expect(Set(ids).count == ids.count)
        let symbols = Set(ids.joined())
        let digits = symbols.filter(\.isNumber)
        let capitals = symbols.filter(\.isUppercase)
        let smalls = symbols.filter(\.isLowercase)
        #expect(digits.count == 10)
        #expect(capitals.count == 26)
        #expect(smalls.count == 26)
        #expect(symbols.count == HikeLink.alphabet.count)
    }

    @Test("the reader's check refuses what is not an id")
    func check() {
        #expect(!HikeLinkIDShape.matches("short"))
        #expect(!HikeLinkIDShape.matches(String(repeating: "a", count: 21) + "-"))
        #expect(!HikeLinkIDShape.matches(String(repeating: "é", count: 22)))
    }
}
