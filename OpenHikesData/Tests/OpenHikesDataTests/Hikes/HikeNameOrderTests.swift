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
        #expect(try Self.sorted(names, in: language) == names)
        #expect(try Self.sorted(names.reversed(), in: language) == names)
    }

    /// Compared composed, each of these two comes after the other. Ć is a
    /// letter after C, so the longer name is first.
    @Test("a name that ends in an accent has one place beside a longer one")
    func anAccentAtTheEndHasOnePlace() throws {
        #expect(try Self.sorted(["Gać", "Gacówka"], in: "pl_PL") == ["Gacówka", "Gać"])
        #expect(try Self.sorted(["Gacówka", "Gać"], in: "pl_PL") == ["Gacówka", "Gać"])
    }

    @Test("ß ties with ss, and a full-width digit with the plain one")
    func spellingsOfOneNameTie() throws {
        #expect(
            try Self.sorted(["Grosser Arber", "Großarl", "Großer Arber"], in: "de_DE")
                == ["Großarl", "Großer Arber", "Grosser Arber"]
        )
        #expect(
            try Self.sorted(["Track 10", "Track 29", "Track 2９"], in: "en_US")
                == ["Track 10", "Track 2９", "Track 29"]
        )
    }

    /// `names` are oldest first, so two that tie change places.
    private static func sorted(_ names: [String], in language: String) throws -> [String] {
        let locale = Locale(identifier: language)
        let context = try Fixture.modelContext()
        let keyed = names.enumerated().map { age, name in
            let hike = Fixture.hike(in: context) { hike in
                hike.title = name
                hike.date = Date(timeIntervalSince1970: 1_700_000_000 + Double(age))
            }
            return (name: name, key: HikeListSort.alphabetical.key(for: hike, verticalMeters: nil, locale: locale))
        }
        return keyed
            .sorted { HikeListSort.alphabetical.precedes($0.key, $1.key, locale: locale) }
            .map(\.name)
    }
}
