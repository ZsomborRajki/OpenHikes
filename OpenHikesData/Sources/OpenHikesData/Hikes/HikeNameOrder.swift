//
//  HikeNameOrder.swift
//  OpenHikesData
//
//  Where a name files in the alphabet of the reader's language. *Alphabetical*
//  in the library and the search on the map both go by it, so that one library
//  has one order.
//

import Foundation

nonisolated public enum HikeNameOrder {
    /// What ``compare(_:_:locale:)`` reads of `name`: folded for case and
    /// width, and canonically decomposed. Make it once a name, before the sort.
    ///
    /// Without either step the comparison contradicts itself. Its own case
    /// option ties "Großer Arber" with "Grosser Arber" and puts "Großarl"
    /// between them, and in Polish it puts the composed "Gać" and "Gacówka"
    /// each after the other.
    public static func key(_ name: String, locale: Locale) -> String {
        name.folding(options: [.caseInsensitive, .widthInsensitive], locale: locale)
            .decomposedStringWithCanonicalMapping
    }

    /// How two keys stand, numbers by value: Track 2 before Track 10. "Track
    /// 02" and "Track 2" are `.orderedSame`, so a sort breaks that tie with
    /// something else.
    ///
    /// `locale` is the reader's, whose language says where a letter files: Ł
    /// between L and M in Polish. Read it once for a sort, because reading
    /// `.current` costs more than comparing two names.
    public static func compare(_ first: String, _ second: String, locale: Locale) -> ComparisonResult {
        first.compare(second, options: .numeric, range: nil, locale: locale)
    }
}
