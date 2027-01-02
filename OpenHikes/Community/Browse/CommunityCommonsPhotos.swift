//
//  CommunityCommonsPhotos.swift
//  OpenHikes
//
//  Wikimedia Commons photographs of the area the *Community* tab last asked
//  about.
//
//  Asked by the tab's own questions, about the part of the area the map is
//  showing: ``CommunityBrowser/photoArea(of:showing:)``. A refill after a block
//  and a pan ask nothing. Each answer replaces the last, as the rows do.
//
//  The trail maker's *Photos* chip decides here too
//  (``TrailPlaceFilter/photosShown``): with it off, nothing is asked and
//  nothing is drawn.
//
//  The files live under the temporary directory, in one folder a launch, and
//  only the next launch's sweep deletes them: a photograph's screen can outlive
//  any number of answers. Each is named by its Commons page, and one already
//  there stands (``WikimediaCommonsSource``), so searching the same area again
//  adds none and changes none under an open screen.
//

import Foundation
import Observation
import OpenHikesData
import os

@MainActor
@Observable
final class CommunityCommonsPhotos {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// What the last answered search found, nearest the middle of its area
    /// first.
    private(set) var photos: [CommonsPhoto] = []

    /// Where a search asks, or `nil` for a launch that must not. See
    /// ``OpenHikesModel/makeTrailPhotoSource()``.
    @ObservationIgnored let source: (any CommonsPhotoSourcing)?
    /// The maker's chips, whose *Photos* is this feature's switch too.
    @ObservationIgnored let filter: TrailPlaceFilter
    /// Whether the maker is up, which draws photographs of its own.
    @ObservationIgnored private let isHidden: () -> Bool
    @ObservationIgnored private var task: Task<Void, Never>?
    /// This launch's directory, which every search downloads into.
    @ObservationIgnored private let directory: URL

    /// - Parameters:
    ///   - isHidden: Observed through whatever it reads, so the map hears about
    ///     the maker opening.
    ///   - root: Where the directories go. A suite passes its own, so that two
    ///     never sweep each other's.
    init(
        source: (any CommonsPhotoSourcing)? = nil,
        filter: TrailPlaceFilter = TrailPlaceFilter(defaults: nil),
        isHidden: @escaping () -> Bool = { false },
        root: URL = FileManager.default.temporaryDirectory
            .appending(path: "CommunityCommonsPhotos", directoryHint: .isDirectory)
    ) {
        self.source = source
        self.filter = filter
        self.isHidden = isHidden
        directory = StagedFiles.freshDirectory(in: root)
        // Not one with nowhere to ask, as every suite's browser is: it would
        // sweep the live one's files.
        if source != nil { StagedFiles.sweep(root, keeping: directory) }
    }

    /// What the map draws: the photographs, while the *Photos* chip is on and
    /// the maker is not up.
    var shown: [CommonsPhoto] {
        filter.photosShown && !isHidden() ? photos : []
    }

    /// Asks what was photographed in `area`, superseding a search still out.
    /// With the *Photos* chip off it forgets what was found.
    func search(in area: CommunitySearchArea) {
        guard let source else { return }
        guard filter.photosShown else {
            clear()
            return
        }
        task?.cancel()
        task = Task { [weak self, directory] in
            let found: [CommonsPhoto]
            do {
                found = try await source.photos(in: area, avoiding: [], downloadingInto: directory)
            } catch {
                if !RequestCancellation.covers(error) {
                    Self.logger.info(
                        "An area's photo search found nothing: \(error.publicLogText, privacy: .public)"
                    )
                }
                found = []
            }
            guard let self, !Task.isCancelled else { return }
            task = nil
            // An empty answer replaces the last one too: the old pictures are
            // of somewhere else.
            photos = found
        }
    }

    /// Forgets every photograph, and leaves their files for a screen that is
    /// still showing one.
    func clear() {
        task?.cancel()
        task = nil
        photos = []
    }

    /// Waits for the search that is out, if any: what a suite waits on.
    func settle() async {
        await task?.value
    }
}
