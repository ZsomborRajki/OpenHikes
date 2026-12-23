//
//  HikeListSort.swift
//  OpenHikesData
//
//  The orders a library can be put in, and what each one reads.
//
//  A hike whose figure is missing sorts last rather than as zero: zero is a
//  claim, a flat walk, and "not worked out yet" is not one.
//
//  Each hike is measured once, by ``key(for:verticalMeters:locale:)``, before the
//  sort. Reading a key can fault a relationship or fold a name, and in the
//  comparator that would run *n log n* times on the main actor every time the
//  list is drawn.
//

import Foundation

public enum HikeListSort: String, CaseIterable, Identifiable {
    case alphabetical = "alphabetical"
    /// Climb *and* descent together: on a loop and an out-and-back they are the
    /// same number, and where they differ the descent is part of what makes the
    /// day hard.
    case hilliest = "hilliest"
    case longest = "longest"
    case mostWalked = "mostWalked"
    /// The default.
    case newest = "newest"

    public var id: String { rawValue }

    /// Spelled out because the lint rule keeps the cases in alphabetical order.
    public static let menuOrder: [Self] = [
        .newest, .alphabetical, .longest, .mostWalked, .hilliest,
    ]

    public var symbol: String {
        switch self {
        case .newest: "calendar"
        case .alphabetical: "textformat.abc"
        case .longest: "ruler"
        case .mostWalked: "figure.hiking"
        case .hilliest: "mountain.2"
        }
    }

    /// Everything this order needs from one hike, read once. `name` is empty
    /// for every order but ``alphabetical``, and `figure` is `nil` for the two
    /// that sort on something else.
    public struct Key {
        /// Bigger is earlier. `nil` for a figure nothing has worked out.
        public let figure: Double?
        /// Folded for case and width, and canonically decomposed.
        public let name: String
        /// What ties fall back to.
        public let date: Date

        public init(figure: Double?, name: String, date: Date) {
            self.figure = figure
            self.name = name
            self.date = date
        }
    }

    /// Measures one hike for this order.
    ///
    /// Hilliest's figure is handed in: whoever sorts a library reads its
    /// sidecars in one fetch, where asking every hike for its own costs a fetch
    /// for each that has none (``HikeLocalState/verticalMeters``).
    ///
    /// `locale` is the one ``precedes(_:_:locale:)`` is given.
    public func key(for hike: Hike, verticalMeters: Double?, locale: Locale) -> Key {
        switch self {
        case .newest:
            Key(figure: nil, name: "", date: hike.date)
        case .alphabetical:
            // Without either step the comparison contradicts itself. Its own
            // case option ties "Großer Arber" with "Grosser Arber" and puts
            // "Großarl" between them, and in Polish it puts the composed "Gać"
            // and "Gacówka" each after the other.
            Key(
                figure: nil,
                name: hike.displayTitle
                    .folding(options: [.caseInsensitive, .widthInsensitive], locale: locale)
                    .decomposedStringWithCanonicalMapping,
                date: hike.date
            )
        case .longest:
            Key(figure: hike.distanceMeters, name: "", date: hike.date)
        case .mostWalked:
            Key(figure: Double(hike.walkCount), name: "", date: hike.date)
        case .hilliest:
            Key(figure: verticalMeters, name: "", date: hike.date)
        }
    }

    /// Whether `first` comes before `second`, reading nothing but the keys.
    /// Ties fall back to the newest.
    ///
    /// `locale` is the reader's, whose language says where a letter files: Ł
    /// between L and M in Polish. Read it once for a sort, because reading
    /// `.current` costs more than comparing two names.
    public func precedes(_ first: Key, _ second: Key, locale: Locale) -> Bool {
        if self == .alphabetical {
            // `.numeric` so that numbers in names sort by value: Track 2 before
            // Track 10. "Track 02" and "Track 2" compare equal, so ties go to
            // the date on `.orderedSame` and not on `!=`, or the order is no
            // longer a strict weak one.
            switch first.name.compare(second.name, options: .numeric, range: nil, locale: locale) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return first.date > second.date
            }
        }
        switch (first.figure, second.figure) {
        case let (left?, right?):
            return left == right ? first.date > second.date : left > right
        case (.some, nil): return true
        case (nil, .some): return false
        case (nil, nil): return first.date > second.date
        }
    }
}

public extension HikeLocalState {
    /// Everything this walk goes up and down, added, or `nil` until both halves
    /// have been measured.
    var verticalMeters: Double? {
        guard let climbMeters, let descentMeters else { return nil }
        return climbMeters + descentMeters
    }
}

public extension Hike {
    /// How many walks this trail has a record of. Counted through the
    /// relationship and not stored, because every writer of a walk would have
    /// to keep a counter.
    var walkCount: Int { walks?.count ?? 0 }
}
