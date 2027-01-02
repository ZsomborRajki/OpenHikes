//
//  HikeImport.swift
//  OpenHikes
//
//  Turning a picked .gpx file into a hike that is actually on disk.
//
//  The save happens here, before anything is told there is a hike, because
//  everything after acts on the claim that it is *kept*: for a file the system
//  copied into the app, ``GPXInbox`` removes the only copy OpenHikes controls.
//  A refused save therefore comes back as a failure of the *storage*, and the
//  inbox copy stays, as the one source to try again from.
//
//  The write goes through a background context and only the hike's id comes
//  back, because serializing the route is the longest part of an import.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// Why a picked file did not become a hike. Wraps ``GPXImport/ImportFailure``
/// rather than adding to it, because the parser could never throw what the
/// store does.
nonisolated enum HikeImportFailure: LocalizedError, Equatable, Sendable {
    /// The file could not become a route. See ``GPXImport/ImportFailure``.
    case file(GPXImport.ImportFailure)
    /// The route was read, and the store refused to keep it. SwiftData's own
    /// diagnostic is logged, not shown.
    case notSaved
    /// Several picked files, some of which did not become hikes: one alert for
    /// all of them.
    case several([FileFailure])

    struct FileFailure: Equatable, Sendable {
        let fileName: String
        let reason: String
    }

    var errorDescription: String? {
        switch self {
        case .file(let failure): failure.errorDescription
        case .several(let failures): String(localized: "\(failures.count) files couldn’t be imported.")
        case .notSaved: String(localized: "This hike couldn’t be saved.")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .file(let failure): failure.recoverySuggestion
        // Says the file is untouched, because a failed import reads as the
        // file's fault, and here the next thing to try is the same file again.
        case .notSaved: String(
            localized: "The file wasn’t changed. Check that the device has storage available, then import it again."
        )
        case .several(let failures):
            failures.map { "\($0.fileName): \($0.reason)" }.joined(separator: "\n")
        }
    }
}

/// What one import did.
enum HikeImportOutcome {
    /// The hiker was asked which tracks and chose none. Nothing to report.
    case canceled
    /// The hikes, at least one and in the file's order, and how many places the
    /// import left out with nothing having said so first: see
    /// ``HikeImport/Imported/unannouncedPlacesPastLimit``.
    case imported([Hike], placesPastLimit: Int = 0)
    case refused(HikeImportFailure)

    /// The file's first hike that is still in the library: the hiker can delete
    /// one while the files picked with it are read.
    var hike: Hike? {
        guard case .imported(let hikes, _) = self else { return nil }
        return hikes.first(where: \.isAttached)
    }

    /// The places the hiker has yet to be told were left out.
    var placesPastLimit: Int {
        guard case .imported(_, let placesPastLimit) = self else { return 0 }
        return placesPastLimit
    }

    /// Whether the app's own copy of the imported file can go.
    ///
    /// A file that could not become a hike will not on the next launch either,
    /// so its copy goes, as does that of a file the hiker wanted nothing of.
    /// After a refused save it stays: the file parsed, and this is the only
    /// source OpenHikes controls. A hike kept without every place lets its copy
    /// go too, because the cap would cut the same places again.
    var discardsSourceCopy: Bool {
        switch self {
        case .canceled, .imported, .refused(.file), .refused(.several): true
        case .refused(.notSaved): false
        }
    }
}

enum HikeImport {
    nonisolated private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "HikeImport"
    )

    /// Parses the file at `url` and returns the hikes it is now kept as: one
    /// for an ordinary file, one per chosen track for a file of several, and
    /// none when none was chosen.
    ///
    /// - Parameter choosing: asked only when the file holds more than one
    ///   track, with the tracks and how many of the file's waypoints lie on
    ///   none of them. Answers the indices to import, empty for none. See
    ///   ``GPXTrackChoice``.
    ///
    /// The chosen tracks are committed together or none of them are: a refused
    /// save that kept three days of a five-day trip would leave the hiker to
    /// work out which three. They share one ``GPXImport/maximumPlaces``,
    /// and one ``GPXImport/maximumPhotographs``.
    static func hikes(
        from url: URL,
        into modelContext: ModelContext,
        choosing: ([GPXImport.Track], Int) async -> [Int],
        save: @Sendable (ModelContext) throws -> Void = { try $0.save() }
    ) async throws(HikeImportFailure) -> Imported {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let contents = try await parsed(url)
        let asks = contents.tracks.count > 1
        let picks = asks ? await choosing(contents.tracks, contents.unplacedWaypoints) : [0]
        guard !picks.isEmpty else { return Imported(hikes: [], unannouncedPlacesPastLimit: 0) }
        let chosen = Set(picks).sorted()
            .filter { contents.tracks.indices.contains($0) }
            .map { (number: $0 + 1, track: contents.tracks[$0]) }
        let placesKept = GPXImport.placesKept(of: chosen.map(\.track))
        let photographsKept = GPXImport.photographsKept(of: chosen.map(\.track))
        let rows = zip(chosen, zip(placesKept, photographsKept)).map { pick, kept in
            let (number, track) = pick
            return PendingRow(
                track: track,
                places: track.numberedPlaces.prefix(kept.0).map(\.element),
                photographs: track.numberedPhotographs.prefix(kept.1).map(\.element),
                // Both settled here, on the actor that owns the UI types they
                // reach: the tint is mixed through SwiftUI's `Color`.
                title: asks
                    ? HikeTitle.imported(trackName: track.name, fileURL: url, trackNumber: number)
                    : HikeTitle.imported(trackName: track.name, fileURL: url),
                tintHex: Hike.randomTintHex()
            )
        }
        let ids = try await stored(rows, in: modelContext.container, save: save)
        var hikes: [Hike] = []
        for id in ids { hikes.append(try imported(id, into: modelContext)) }
        // Counted only when nothing asked: the confirmation has already said
        // what the caps would cut.
        let pastLimit = rows.reduce(0) { cut, row in
            cut + row.track.numberedPlaces.count - row.places.count
                + row.track.numberedPhotographs.count - row.photographs.count
        }
        return Imported(hikes: hikes, unannouncedPlacesPastLimit: asks ? 0 : pastLimit)
    }

    struct Imported {
        /// In the file's order. Empty only when the hiker chose no track.
        let hikes: [Hike]
        /// How many places were left out past ``GPXImport/maximumPlaces``, and
        /// photographs past ``GPXImport/maximumPhotographs``, with nothing
        /// having said so: a file of one track, which asks nothing.
        /// Zero after a confirmation, whose footer counted the cut first.
        let unannouncedPlacesPastLimit: Int
    }

    struct PendingRow: Sendable {
        let track: GPXImport.Track
        /// The start of the track's own places, as far as the import's cap
        /// reaches.
        let places: [TrailPlace]
        /// The same of its photographs.
        let photographs: [GPXImport.Photograph]
        let title: String
        let tintHex: String
    }

    /// Builds the rows and commits them, off the main actor: for a few hundred
    /// thousand points `save()` takes hundreds of milliseconds. The context is
    /// made, used and dropped inside this call, and only the hikes' ids leave
    /// it.
    @concurrent
    nonisolated private static func stored(
        _ rows: [PendingRow],
        in container: ModelContainer,
        save: @Sendable (ModelContext) throws -> Void
    ) async throws(HikeImportFailure) -> [UUID] {
        assertOffMainThread(
            "Serializing an imported route must stay off the main thread"
        )
        let context = ModelContext(container)
        var ids: [UUID] = []
        for row in rows {
            let track = row.track
            let hike = Hike(
                title: row.title,
                distanceMeters: track.distanceMeters,
                date: track.startTime ?? .now,
                tintHex: row.tintHex,
                route: track.route,
                trackDescription: track.trackDescription,
                author: track.author,
                keywords: track.keywords
            )
            hike.photos = row.photographs.map(placeOnlyPhoto)
            context.insert(hike)
            // After the insert: a relationship assigned to a hike that is not
            // in a context yet has nowhere to put its rows.
            hike.replacePlaces(with: row.places, in: context)
            ids.append(hike.id)
        }
        do {
            try save(context)
        } catch {
            // The rows go with the context, which is this call's alone. A
            // pending insert left where a *later* save might accept it would
            // bring the hike back after the hiker was told it was not saved.
            logger.error(
                """
                An imported hike could not be saved: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            throw .notSaved
        }
        return ids
    }

    /// One of the file's photo waypoints as a row on the imported hike, with a
    /// place, a time and ``HikePhoto/isPlaceOnly`` set, since there are no bytes
    /// for ``HikePhotoStore``.
    nonisolated private static func placeOnlyPhoto(_ photograph: GPXImport.Photograph) -> HikePhoto {
        HikePhoto(
            capturedAt: photograph.capturedAt,
            coordinate: photograph.coordinate,
            isPlaceOnly: true
        )
    }

    /// The committed row, in the context the screen draws from. Fetched,
    /// because a `@Model` cannot cross from the context that wrote it.
    private static func imported(
        _ id: UUID,
        into modelContext: ModelContext
    ) throws(HikeImportFailure) -> Hike {
        let descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })
        guard let hike = try? modelContext.fetch(descriptor).first else {
            // On disk, and unreadable from here. Reported as not saved, which
            // keeps the inbox copy: a duplicate on the next attempt is
            // recoverable and a deleted copy is not.
            logger.error("An imported hike was saved but could not be read back")
            throw .notSaved
        }
        return hike
    }

    /// The file read off the main actor, but inside the importing task, whose
    /// priority it keeps. Cancelling that task does not stop it, because
    /// `XMLParser.parse()` checks nothing: ``GPXImport/Limits`` is what bounds
    /// a parse.
    @concurrent
    nonisolated static func parsed(_ url: URL) async throws(HikeImportFailure) -> GPXImport.Contents {
        assertOffMainThread("GPX parsing and route preparation must stay off the main thread")
        do throws(GPXImport.ImportFailure) {
            return try GPXImport.loadAll(from: url)
        } catch {
            throw .file(error)
        }
    }
}
