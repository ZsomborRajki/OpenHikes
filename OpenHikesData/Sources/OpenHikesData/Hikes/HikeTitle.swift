//
//  HikeTitle.swift
//  OpenHikesData
//
//  What a hike may be called, and the one place that decides it.
//  ``BoundedText`` has the reason a name is bounded where it is entered, and
//  why by two bounds.
//

import Foundation

nonisolated public enum HikeTitle {
    /// The longest name a hike may be given, in the characters a person would
    /// count: ``TextBound/title``, which has the reason for the number.
    public static let maximumCharacters = TextBound.title.characters

    /// The same bound in bytes, 512.
    public static let maximumUTF8Bytes = TextBound.title.utf8Bytes

    /// A name as it should be stored: trimmed, bounded, and `nil` when there is
    /// nothing left worth storing.
    public static func bounded(_ raw: String?) -> String? {
        BoundedText.bounded(raw, to: .title)
    }

    /// The name an imported track gets: its own `<name>` when it has a usable
    /// one, otherwise the file it arrived in. Both are the sender's, so both
    /// are bounded.
    public static func imported(trackName: String?, fileURL: URL) -> String {
        bounded(trackName)
            ?? bounded(fileURL.deletingPathExtension().lastPathComponent)
            ?? ""
    }

}

/// What a name typed into a field means for the hike behind it: three answers.
///
/// *Unchanged* is not *renamed*: ``Hike/displayTitle`` falls back to
/// ``Hike/title``, so a field left alone and written back would turn the hike's
/// own title into a custom name that matches it, and cost a sync.
///
/// *Cleared* is not *unchanged*: emptying the field means "go back to what this
/// hike was called", which is a `customName` of `nil`.
nonisolated public enum HikeTitleEdit: Equatable {
    /// Put this on the hike as its custom name, or `nil` to take the custom
    /// name off.
    case renamed(String?)
    /// Write nothing.
    case unchanged

    public static func of(_ draft: String, against displayTitle: String) -> Self {
        let bounded = HikeTitle.bounded(draft)
        // As it stands too: a stored name can be older than the bound.
        return draft == displayTitle || (bounded ?? "") == displayTitle ? .unchanged : .renamed(bounded)
    }
}
