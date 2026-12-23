//
//  BoundedText.swift
//  OpenHikesData
//
//  How long a piece of free text may be, and the one place that decides it.
//
//  Text is bounded where a person or a file *enters* it. Left to whoever reads
//  it later, every payload, snapshot and record would have to defend itself,
//  and one of them will not. A file delivered to `Documents/Inbox` is read
//  unattended, so "nobody would type that" is not a bound.
//
//  **Two bounds, and neither implies the other.** A `Character` has no length
//  limit: a base letter followed by ten thousand combining marks is *one*
//  character and forty kilobytes. A byte count alone stores half an emoji.
//
//  **Truncation is silent**, because the cut lands well past the point where
//  the text is still doing its job.
//

import Foundation

/// A ceiling on one kind of free text, in both units.
nonisolated public struct TextBound: Equatable, Sendable {
    /// Counted in the characters a person would count.
    public let characters: Int
    /// The same ceiling in the unit storage and payloads are rationed in. Four
    /// bytes per character is what a single-scalar emoji costs in UTF-8.
    public var utf8Bytes: Int { characters * 4 }

    public init(characters: Int) {
        self.characters = characters
    }
}

nonisolated extension TextBound {
    private static let titleCharacters = 128
    private static let creditCharacters = 64
    private static let notesCharacters = 4096
    private static let keywordsCharacters = 256

    /// A hike's name. The most a title can cost the Live Activity's 4 KB
    /// payload: `HikeActivityTests` in the shared package proves the payload
    /// fits at this number.
    public static let title = Self(characters: titleCharacters)

    /// A person's name, as a credit: a GPX file's `metadata/author`, and the
    /// name a hiker publishes a walk under. Half a title, because it shares one
    /// line with a distance and a photo count.
    public static let credit = Self(characters: creditCharacters)

    /// Prose about a walk: a GPX `<desc>`, `<cmt>` or `metadata/desc`, and the
    /// description that travels with a shared hike.
    ///
    /// Room for several paragraphs of route notes. The column is mirrored, and
    /// a `CKRecord`'s own fields are capped at 1 MB: a description past that
    /// would leave the hike permanently unsynced with nothing but a diagnostic
    /// to say so.
    public static let notes = Self(characters: notesCharacters)

    /// A GPX file's `metadata/keywords`: room for a few dozen.
    public static let keywords = Self(characters: keywordsCharacters)
}

/// Trims and bounds free text.
nonisolated public enum BoundedText {
    /// `raw` trimmed and cut to `bound`, or `nil` when there is nothing left
    /// worth storing.
    public static func bounded(_ raw: String?, to bound: TextBound) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        // `prefix` counts `Character`s, so the cut cannot split a flag or a
        // skin-toned emoji.
        var text = trimmed.count > bound.characters
            ? String(trimmed.prefix(bound.characters))
            : trimmed
        // Drops a whole grapheme cluster at a time. A `utf8` prefix would store
        // half an emoji.
        while text.utf8.count > bound.utf8Bytes {
            text.removeLast()
        }
        // Trimmed again because a cut can expose whitespace that was interior,
        // and can leave nothing when the first character alone outweighs the
        // budget.
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    /// The same, for a caller that has nowhere to put an absent value.
    public static func boundedOrEmpty(_ raw: String?, to bound: TextBound) -> String {
        bounded(raw, to: bound) ?? ""
    }
}
