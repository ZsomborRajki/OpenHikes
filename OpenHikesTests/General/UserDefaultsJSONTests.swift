//
//  UserDefaultsJSONTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("JSON values in the settings")
struct UserDefaultsJSONTests {
    private struct Kept: Codable, Equatable {
        var name: String
        var height: Double
        var at: Date
    }

    private static let key = "test.value"
    private static let hut = Kept(name: "Hut", height: 1410.5, at: Date(timeIntervalSinceReferenceDate: 700_000_000))

    private let defaults = Scratch.defaults()

    @Test("a value comes back as it was written")
    func valueComesBack() {
        #expect(defaults.json(Kept.self, forKey: Self.key) == nil, "nothing is stored yet")

        defaults.setJSON(Self.hut, forKey: Self.key)

        #expect(defaults.json(Kept.self, forKey: Self.key) == Self.hut)
    }

    /// Five features read what earlier builds wrote through this one decoder,
    /// so a date strategy set on it would lose all of theirs.
    @Test("a value an installed build stored still reads")
    func installedValueReads() {
        defaults.set(Data(#"{"name":"Hut","height":1410.5,"at":700000000}"#.utf8), forKey: Self.key)

        #expect(defaults.json(Kept.self, forKey: Self.key) == Self.hut)
    }

    @Test("a value that cannot be read gives nil and stays")
    func unreadableValueStays() {
        let unreadable = Data("not json".utf8)
        defaults.set(unreadable, forKey: Self.key)

        #expect(defaults.json(Kept.self, forKey: Self.key) == nil)
        #expect(defaults.data(forKey: Self.key) == unreadable)
    }

    @Test("a value that cannot be written leaves what was there")
    func unwritableValueLeavesTheLast() {
        defaults.setJSON(Self.hut, forKey: Self.key)
        var unwritable = Self.hut
        unwritable.height = .infinity

        defaults.setJSON(unwritable, forKey: Self.key)

        #expect(defaults.json(Kept.self, forKey: Self.key) == Self.hut)
    }
}
