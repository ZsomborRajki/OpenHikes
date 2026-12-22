//
//  PhotoPagePosition.swift
//  OpenHikes
//
//  Which page of a photo gallery the bars are about: its title, its caption,
//  the buttons over the pages and where a step to the next one goes from.
//
//  The page is the paged scroll view's `scrollPosition`, and a scroll view
//  does not always name one. The full-screen gallery's reports `nil` for a
//  moment after it opens, which a first swipe lands in, and any may while
//  its host is being removed. Read as reported, that `nil` was no photograph
//  at all: the title said *Photo* for a frame, and the buttons that need a
//  photograph left the bar and came back. So the bars go on describing the
//  last page the scroll view named, and before it has named one the
//  photograph the gallery was opened on.
//
//  One rule for every gallery that pages this way: the hiker's own
//  (``HikePhotoViewer``), a shared hike's (``CommunityPhotoViewer``) and the
//  share form's (``CommunitySharePhotoViewer``). The share form's scroll view
//  was not seen to name no page on a swipe, but its first pass, before the
//  opening page is set, read as none too.
//
//  ``reported`` is the scroll view's binding, and the page it names is kept
//  in the same write. Copied across by an `onChange` instead, it was a second
//  write to the gallery's state, and so a second pass of its body, on opening
//  and on every page turned: 36 passes against 28 over three openings and six
//  turns of the hiker's own gallery.
//

nonisolated struct PhotoPagePosition<ID: Hashable>: Equatable {
    /// The page the scroll view rests on, as it reports it: what its
    /// `scrollPosition` is bound to, and what the gallery writes to turn it.
    var reported: ID? {
        didSet { if let reported { lastNamed = reported } }
    }

    /// The last page ``reported`` named.
    private var lastNamed: ID?

    /// The page the bars describe: the one reported, the last one named while
    /// none is, and before any has been the photograph the gallery was opened
    /// on.
    ///
    /// A photograph since taken out of the gallery is still the answer, and
    /// the bars find no page for it, as they would for one reported.
    func current(opening: ID) -> ID {
        reported ?? lastNamed ?? opening
    }
}
