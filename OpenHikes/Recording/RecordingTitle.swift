//
//  RecordingTitle.swift
//  OpenHikes
//
//  The name a recording is offered: the town it started in, the trail it
//  mostly followed, a word for a loop, and the day, in the owner's order.
//  "Schönau am Königssee – Malerwinkel Loop – 20 Nov 2026".
//  `HikeRecorder+PlaceName.swift` finds the parts. One the walk does not have
//  is left out, and with neither a town nor a trail the answer is `nil`.
//
//  **The word for a loop** is said only of a walk ``RouteShape`` calls one,
//  and never twice: a trail called "Malerwinkel-Rundweg" has said it, in the
//  language of its country. ``saysLoop(_:)`` listens widely, because a name it
//  misses says it twice and one it mishears only goes without. Each language
//  sets the word beside the trail's name without changing the name, whose
//  gender and case nothing here knows.
//
//  **A name too long for a title.** ``HikeTitle`` cuts from the end, and a
//  route relation's name can be a paragraph. So the day, the loop's word and
//  the separators take their room first, or two walks of one trail would be
//  offered one name. The town and the trail share what is left.

import Foundation
import OpenHikesData

nonisolated enum RecordingTitle {
    /// What stands between two parts of a name.
    static let separator = " – "

    /// The name of a walk with these parts, or `nil` when it has neither a
    /// town nor a trail to be named for. Bounded through ``HikeTitle``,
    /// because both names arrive over the network.
    ///
    /// - Parameters:
    ///   - city: The town the walk started in.
    ///   - trail: The trail it mostly followed.
    ///   - shape: The line it drew. Only a loop is said, and only beside a
    ///     trail's name.
    ///   - date: When it started.
    static func title(
        city: String?,
        trail: String?,
        shape: RouteShape?,
        date: Date,
        calendar: Calendar = .current
    ) -> String? {
        let trailName = named(trail)
        // A trail whose name says the town says it once.
        let town = named(city).flatMap { town in
            trailName.map { says($0, town) } == true ? nil : town
        }
        guard town != nil || trailName != nil else { return nil }
        let isLoop = shape == .loop && trailName.map { !saysLoop($0) } ?? false
        let dayPart = day(date, calendar: calendar)

        var room = Room()
        room.take(dayPart)
        room.take(separator)
        if town != nil, trailName != nil { room.take(separator) }
        if isLoop { room.take(loop("")) }
        let fittedTown = town.flatMap { room.fit($0, leavingRoomFor: trailName) }
        let fittedTrail = trailName.flatMap { room.fit($0) }
        guard fittedTown != nil || fittedTrail != nil else { return nil }
        let trailPart = fittedTrail.map { isLoop ? loop($0) : $0 }
        return HikeTitle.bounded(
            [fittedTown, trailPart, dayPart]
                .compactMap(\.self)
                .joined(separator: separator)
        )
    }

    /// A trail's name with the word for a loop beside it.
    private static func loop(_ name: String) -> String {
        String(localized: "\(name) Loop")
    }

    /// What is left of a title's bound, in both its units.
    private struct Room {
        /// The bytes a bound allows each of its characters.
        private static let bytesPerCharacter = HikeTitle.maximumUTF8Bytes / HikeTitle.maximumCharacters

        private var characters = HikeTitle.maximumCharacters
        private var utf8Bytes = HikeTitle.maximumUTF8Bytes

        /// Gives `text` its room whole. The parts' counts can only overstate
        /// the joined text, where an opening combining mark joins the
        /// character before it.
        mutating func take(_ text: String) {
            characters -= text.count
            utf8Bytes -= text.utf8.count
        }

        /// As much of `name` as fits, trimmed, and `nil` when none of it does.
        /// Whatever it takes is taken.
        ///
        /// - Parameter other: The part still to come, which is left what it
        ///   needs, or half the room when it needs more, so that neither name
        ///   crowds the other out.
        mutating func fit(_ name: String, leavingRoomFor other: String? = nil) -> String? {
            let characterRoom = other.map { max(characters / 2, characters - $0.count) } ?? characters
            let byteRoom = other.map { max(utf8Bytes / 2, utf8Bytes - $0.utf8.count) } ?? utf8Bytes
            let allowed = min(characterRoom, byteRoom / Self.bytesPerCharacter)
            let fitted = BoundedText.bounded(name, to: TextBound(characters: max(0, allowed)))
            if let fitted { take(fitted) }
            return fitted
        }
    }

    /// The day every default name ends with.
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar))
    }

    /// Whether a trail's name says `town` in it, as whole words ("Zermatt
    /// Höhenweg") and not inside another, as "Au" is in "Aurach".
    static func says(_ trail: String, _ town: String) -> Bool {
        let townWords = words(of: town)
        let trailWords = words(of: trail)
        guard !townWords.isEmpty, townWords.count <= trailWords.count else { return false }
        return (0...(trailWords.count - townWords.count)).contains { start in
            trailWords[start..<(start + townWords.count)].elementsEqual(townWords)
        }
    }

    /// Whether a trail's own name already says it is a loop.
    static func saysLoop(_ name: String) -> Bool {
        folded(name)
            .split { !$0.isLetter }
            .contains { word in
                loopWords.contains(String(word)) || loopStems.contains { word.contains($0) }
            }
    }

    /// A name's words, folded as the lists below are compared.
    private static func words(of text: String) -> [Substring] {
        folded(text).split { !$0.isLetter && !$0.isNumber }
    }

    /// A part with something in it, trimmed.
    private static func named(_ part: String?) -> String? {
        guard let name = part?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return nil
        }
        return name
    }

    /// A name without case or accents, so that "Pętla", "PĘTLA" and "petla"
    /// are one word.
    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Words that mean a loop when they stand alone in a name.
    private static let loopWords = Set(
        [
            "loop", "circuit", "circular", "round",
            "runde",
            "boucle", "tour",
            "circuito", "vuelta", "anillo",
            "anello", "giro",
            "коло", "навколо",
            "dookoła", "wokół",
            "rondje", "ommetje",
            "slinga", "rundan",
        ].map(folded)
    )

    /// Pieces of a word that mean a loop wherever they stand in it, for the
    /// languages that build it into a longer one ("Seerundweg") or decline it
    /// ("кольцевой", "pętli").
    private static let loopStems = [
        "rundweg", "rundwander", "rundtour", "rundgang", "rundkurs", "rundstrecke", "rundtur",
        "кольц", "круг",
        "кільц",
        "pętl", "okrężn",
        "körtúra", "körút", "körséta",
        "rondwandel",
        "okruh",
    ].map(folded)
}
