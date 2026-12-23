//
//  HikeNameOrderTests.swift
//  OpenHikesDataTests
//
//  *Alphabetical* in the reader's language. The app's `HikeListSortTests` holds
//  what every language shares: numbers by value, and ties by date.
//

import Foundation
import OpenHikesData
import SwiftData
import Testing

@Suite("Hike names in the reader's alphabet")
struct HikeNameOrderTests {
    @Test("a letter files where the reader's language puts it", arguments: [
        ("en_US", ["ähre", "Alm", "Écrins", "Lubań", "Łysica", "Örebro", "Orsa", "Zakopane"]),
        ("pl_PL", ["Cergowa", "Ćwilin", "Lubań", "Łysica", "mała Fatra", "Sokolica", "Śnieżka", "Tarnica", "Zakopane"]),
        ("uk_UA", ["Говерла", "Ґрунь", "Еней", "Єднання", "Івано-Франківськ", "Їжак", "Карпати", "Яремче"]),
        ("sv_SE", ["Abisko", "Orsa", "Zinkgruvan", "Åre", "Ängelholm", "Örebro"]),
        ("hr_HR", ["Cres", "Čabar", "Dubrovnik", "Đakovo", "Zadar", "Žumberak"]),
        ("tr_TR", ["Hasan", "ırmak", "Işıklı", "izmir", "Kaçkar", "Sivas", "Şile"]),
        ("cs_CZ", ["Cesta", "Čertovka", "Hora", "Chopok", "Islám"]),
    ])
    func followsTheLanguage(language: String, names: [String]) throws {
        let locale = Locale(identifier: language)
        let keys = try Self.keys(for: names.reversed())

        let sorted = keys.sorted { HikeListSort.alphabetical.precedes($0.key, $1.key, locale: locale) }

        #expect(sorted.map(\.name) == names)
    }

    /// Left composed, each of these two comes after the other, and a sort may
    /// then put the names around them anywhere.
    @Test("a name that ends in an accent has one place beside a longer one")
    func anAccentAtTheEndHasOnePlace() throws {
        let polish = Locale(identifier: "pl_PL")
        let keys = try Self.keys(for: ["Gacówka", "Gać"]).map(\.key)

        #expect(HikeListSort.alphabetical.precedes(keys[0], keys[1], locale: polish))
        #expect(!HikeListSort.alphabetical.precedes(keys[1], keys[0], locale: polish))
    }

    /// One date for all of them, so that no tie puts a list right by itself.
    private static func keys(for names: [String]) throws -> [(name: String, key: HikeListSort.Key)] {
        let context = try Fixture.modelContext()
        return names.map { name in
            let hike = Fixture.hike(in: context) { hike in
                hike.title = name
                hike.date = Date(timeIntervalSince1970: 1_700_000_000)
            }
            return (name, HikeListSort.alphabetical.key(for: hike, verticalMeters: nil))
        }
    }
}
