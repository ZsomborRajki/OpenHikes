//
//  HikeListSort.swift
//  OpenHikes
//
//  The orders a library can be put in, and what each one reads.
//
//  The orders have different costs, which is why this is a type rather than a
//  closure. Date, name and length are stored on ``Hike``; how many times a trail
//  has been walked is a relationship to count; and Hilliest combines derived
//  climb and descent cached in the device-local ``HikeLocalState``. Deriving
//  those figures walks every point of a route, so ``HikeListMetrics`` measures
//  them off the main actor and the sort reads the cache. Route work stays out
//  of SwiftUI bodies.
//
//  A hike whose figure is missing sorts last rather than as zero. Zero is a
//  claim — a flat walk — and "not worked out yet" is not one.
//
//  ## Why the keys are worked out before the sort and not during it
//
//  Reading a key can fault `walkCount`'s SwiftData relationship, and names need
//  locale-aware folding. Doing that work in the comparator repeats it *n log n*
//  times on the main actor, inside a body pass, every time the list is drawn.
//
//  So each hike is measured once — ``key(for:verticalMeters:)`` — and the sort
//  runs on plain `Double`s and `String`s. The readings drop from *n log n* to
//  *n*, and what is left is comparisons of numbers and folded names, the
//  digits in a name compared by value. The
//  elevation sidecar is not read even *n* times: the caller reads every
//  sidecar it needs in one fetch and hands each hike its figure.
//

import Foundation

public enum HikeListSort: String, CaseIterable, Identifiable {
    case alphabetical = "alphabetical"
    /// Climb *and* descent together, as one order rather than two.
    ///
    /// They are the same number on a loop and on an out-and-back — you come
    /// down what you went up — so two entries would have offered a hiker the
    /// same list twice. Where they do differ, a point-to-point that mostly
    /// falls, the descent is still what makes the day hard, so adding them is
    /// truer than picking one.
    case hilliest = "hilliest"
    case longest = "longest"
    case mostWalked = "mostWalked"
    /// The order this app has always drawn, and the one it goes back to.
    case newest = "newest"

    public var id: String { rawValue }

    /// The menu's order is explicit rather than following the alphabetical
    /// declarations the lint rule asks for. Newest is first because it is
    /// the default and the one most often being returned to.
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

    /// Whether this order needs cached elevation figures.
    ///
    /// Only ``hilliest`` does. The list validates and fills that cache outside
    /// its body; other orders need no route work.
    public var needsElevation: Bool {
        switch self {
        case .hilliest: true
        case .newest, .alphabetical, .longest, .mostWalked: false
        }
    }

    /// Everything this order needs from one hike, read once.
    ///
    /// `name` is empty for every order but ``alphabetical``, and `figure` is
    /// `nil` for the two that sort on something else — filling either for an
    /// order that does not read it would pay a relationship fault or a fold
    /// for nothing.
    public struct Key {
        /// Bigger is earlier. `nil` for a figure nothing has worked out, which
        /// sorts last.
        public let figure: Double?
        /// Folded for comparison — see ``HikeListSort/key(for:verticalMeters:)``.
        public let name: String
        /// The order underneath every other one.
        public let date: Date

        public init(figure: Double?, name: String, date: Date) {
            self.figure = figure
            self.name = name
            self.date = date
        }
    }

    /// Measures one hike for this order.
    ///
    /// Hilliest's figure is handed in rather than read here: it lives in the
    /// hike's device-local sidecar — see ``HikeLocalState/verticalMeters`` —
    /// and a library's sidecars are read in one fetch by whoever sorts it. A
    /// hike reads its own sidecar with a fetch, and remembers the row it
    /// found but not that it found none, so asking every hike costs a fetch
    /// per hike that has none.
    public func key(for hike: Hike, verticalMeters: Double?) -> Key {
        switch self {
        case .newest:
            Key(figure: nil, name: "", date: hike.date)
        case .alphabetical:
            // Folded once here rather than compared with a locale n log n
            // times: case and diacritics are removed so *Écrins* files under E
            // where a hiker looks for it, and what is left compares as plain
            // text. `.current` because the folding of a letter is a question
            // about the reader's language, not about the string.
            Key(
                figure: nil,
                name: hike.displayTitle.folding(
                    options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    locale: .current
                ),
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
    ///
    /// Ties fall back to the newest, which is the order underneath all of
    /// these: two hikes of the same length, or two that have never been
    /// walked, are still one walk older than the other.
    public func precedes(_ first: Key, _ second: Key) -> Bool {
        if self == .alphabetical {
            // `.numeric` so the numbers the app writes into names sort by
            // value: Track 2 before Track 10, May 9 before May 10. The names
            // are folded already, so nothing here needs a locale. Ties go to
            // the date on `.orderedSame`, not on `!=`, so "Track 02" and
            // "Track 2", which compare equal, still tie and the order stays a
            // strict weak one.
            switch first.name.compare(second.name, options: .numeric) {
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
    /// Everything this walk goes up and down, added.
    ///
    /// `nil` until both halves have been measured — see ``climbMeters``. Half
    /// a figure is not a smaller figure, it is an unfinished one, and sorting
    /// on it would put a hike wherever the measured half happened to land.
    var verticalMeters: Double? {
        guard let climbMeters, let descentMeters else { return nil }
        return climbMeters + descentMeters
    }
}

public extension Hike {
    /// How many walks this trail has a record of.
    ///
    /// Read through the relationship rather than stored, which means faulting
    /// it once per hike the first time a library is sorted this way. That is
    /// the cost of an order a hiker asked for, paid once — the alternative is
    /// a counter on the row that every writer of a walk has to remember to
    /// keep, and the first one that forgets makes the list quietly wrong.
    var walkCount: Int { walks?.count ?? 0 }
}
