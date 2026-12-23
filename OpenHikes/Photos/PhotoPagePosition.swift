//
//  PhotoPagePosition.swift
//  OpenHikes
//
//  Which page of a photo gallery the bars are about.
//
//  A paged scroll view's `scrollPosition` can be `nil`: for a moment after the
//  full-screen gallery opens, and while its host is being removed. So the bars
//  go on describing the last page it named, and before that the photograph the
//  gallery was opened on.
//
//  The last page is kept in the same write as ``reported``. Copied across by an
//  `onChange`, it is a second write to the gallery's state, and a second pass
//  of its body for every page turned.
//

nonisolated struct PhotoPagePosition<ID: Hashable>: Equatable {
    /// The page the scroll view rests on, as it reports it: what its
    /// `scrollPosition` is bound to, and what the gallery writes to turn it.
    var reported: ID? {
        didSet { if let reported { lastNamed = reported } }
    }

    /// The last page ``reported`` named.
    private var lastNamed: ID?

    /// The page the bars describe. A photograph since taken out of the gallery
    /// is still the answer, and the bars find no page for it.
    func current(opening: ID) -> ID {
        reported ?? lastNamed ?? opening
    }
}
