//
//  CreationTipsAudience.swift
//  OpenHikes
//
//  Whether the two tips about making a hike, *Record a Hike* and *Make a
//  Trail*, are for this hiker.
//
//  The owner's rule is that an existing hiker is never told how to make a
//  hike. TipKit cannot tell a first install from an update, so the list is the
//  witness: the two are for a list with nothing in it, and retire together the
//  first time it holds a hike.
//
//  A hiker who taps one of the pill's buttons on an empty list is a new hiker
//  making their first hike, which ``AppTips`` keeps in TipKit's store. From
//  then on nothing the list holds retires the two, or the hike the first tip
//  asks for would retire the second.
//
//  It cannot see a list still on its way from iCloud, which reads as empty:
//  until the first import lands, an existing hiker on a new phone is shown the
//  tips.
//

import OpenHikesData

nonisolated struct CreationTipsAudience: Equatable {
    nonisolated enum Library: Equatable {
        case empty
        case hasHikes
        /// Not yet reported, which counts as *not empty*, so that an existing
        /// hiker never sees the two, not even before the list has loaded.
        case notLoaded
    }

    /// What the list was last reported to hold.
    private(set) var library = Library.notLoaded
    /// Whether this hiker began their first hike from the map's pill, handed
    /// back to every launch by ``AppTips``.
    private(set) var isNewHiker: Bool

    init(isNewHiker: Bool) {
        self.isNewHiker = isNewHiker
    }

    /// Whether the map may draw the two now: a new hiker's, or a list known
    /// to be empty.
    var wantsTips: Bool { isNewHiker || library == .empty }

    /// Hears what the list holds, and answers whether the two retire for good:
    /// the first time it holds a hike, unless this is a new hiker.
    mutating func libraryDidLoad(holdsAHike: Bool) -> Bool {
        let reported = holdsAHike ? Library.hasHikes : .empty
        guard library != reported else { return false }
        library = reported
        return holdsAHike && !isNewHiker
    }

    /// Hears that one of the pill's two buttons was tapped, and answers
    /// whether that has just made this a new hiker. Only on a list known to be
    /// empty: one not yet loaded could be an existing hiker's.
    mutating func pillUsed() -> Bool {
        guard library == .empty, !isNewHiker else { return false }
        isNewHiker = true
        return true
    }

    /// Whether `hikes` holds a hike. A recording in progress is not one: its
    /// draft is a real row, which a discard deletes again. It stops at the
    /// first finished hike, so a list read newest first costs a row or two.
    @MainActor
    static func holdsAHike(_ hikes: [Hike]) -> Bool {
        hikes.contains { !$0.isRecording }
    }
}
