//
//  ElevationSquareLibrary.swift
//  OpenHikes
//
//  Heights for the points of a line that has none, each read off the four
//  posts around it in the elevation squares (``ElevationSquareGrid``). The
//  relief of the Terrain maps is shaded from squares read through here too
//  (``ReliefSquares``). ``SquareReader`` says where a square comes from.
//
//  An answer is every square the points need, or none, because heights for
//  some points and not others would pair up wrongly
//  (``CuratedElevationSourcing``).
//
//  - A square with no tile, in an archive that is the whole world, is sea at
//    0 m.
//  - A point whose four posts are not all heights, on ground Copernicus
//    withholds, is `nan`. A line with one gets no profile
//    (``CuratedElevationSourcing/samples(of:)``), rather than a grade drawn
//    across ground nobody measured.
//  - Squares are read from the disk for each answer and not held in memory:
//    one decodes in about a millisecond.
//

import Algorithms
import CoreLocation
import Foundation
import os

nonisolated struct ElevationSquareLibrary: CuratedElevationSourcing {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Elevation")

    /// Over three hundred kilometres of line in the Alps, and about 6 MB. A
    /// longer line gets no heights: its readings, two hundred at most, would
    /// be too far apart to draw a profile anybody could read.
    static let maximumSquaresPerRequest = 64

    /// Eight of the longest answers: some 70 MB in the Alps, a square being a
    /// third larger as a file here. The maps' relief (``ReliefSquares``) keeps
    /// its squares in the same folder, and an afternoon's panning is a few
    /// hundred: with fewer kept, it pushes out the squares of a line.
    static let maximumFiles = 512

    static let requestTimeout = TrailCellLibrary.requestTimeout
    /// Twice the day hikes', because a long line's squares are larger.
    static let resourceTimeout = TrailCellLibrary.resourceTimeout * 2

    static func defaultDirectory() -> URL? {
        OverpassCache.folder("ElevationSquares")
    }

    /// Shared, so that the server's list of archives is read once an hour and
    /// not once an answer. Asked for only behind the composition root's
    /// guards, so no suite reaches it.
    static let live = Self(
        database: SquareArchiveServer.live(
            .elevation,
            requestTimeout: requestTimeout,
            resourceTimeout: resourceTimeout
        ),
        downloads: OfflineCountryArchives.shared
    )

    /// A square read as `nil` is sea.
    private let reader: SquareReader<ElevationSquareFile?>

    /// - Parameter directory: A suite must pass one of its own, because the
    ///   default is the app's `Caches`: see *Deliberate test seams* in the
    ///   repository instructions.
    init(
        database: any TrailCellFetching,
        downloads: (any DownloadedSquares)? = nil,
        directory: URL? = Self.defaultDirectory(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        reader = SquareReader(
            set: .elevation,
            database: database,
            downloads: downloads,
            store: directory.map { TrailCellStore(directory: $0, maximumFiles: Self.maximumFiles, clock: clock) },
            empty: (file: nil, bytes: Data()),
            logger: Self.logger,
            decode: Self.file(named:decoding:)
        )
    }

    @concurrent
    func heights(at coordinates: [CLLocationCoordinate2D]) async throws -> [Double] {
        guard !coordinates.isEmpty else { return [] }
        let neighborhoods = coordinates.map { coordinate in
            ElevationSquareGrid.posts(aroundLatitude: coordinate.latitude, longitude: coordinate.longitude)
        }
        let squares = Array(
            neighborhoods.lazy
                .compactMap(\.self)
                .flatMap(\.posts)
                .map { ElevationSquareGrid.place(of: $0).square }
                .uniqued()
        )
        guard squares.count <= Self.maximumSquaresPerRequest else {
            Self.logger.notice("A line crosses \(squares.count, privacy: .public) elevation squares: too many to read.")
            throw CuratedElevationFailure.tooLong
        }
        let read = try await files(of: squares)
        return neighborhoods.map { around in
            around?.height { post in
                let place = ElevationSquareGrid.place(of: post)
                // Every square asked for is in `read`, or the answer threw.
                guard let square = read[place.square] else { return nil }
                guard let file = square else { return 0 }
                return file.height(at: place.index)
            } ?? .nan
        }
    }
}

// MARK: - Reading the squares

nonisolated extension ElevationSquareLibrary {
    /// Every square of `squares`, `nil` for sea. Throws when any of them cannot
    /// be had.
    func files(of squares: [ElevationSquare]) async throws -> [ElevationSquare: ElevationSquareFile?] {
        let names = squares.map(ElevationSquareGrid.recordName(for:))
        let reading = try await reader.read(names)
        switch reading.shortfall {
        case nil: return Self.files(of: squares, named: names, in: reading)
        case .uncovered: throw CuratedElevationFailure.uncovered
        case .unreachable, .unreadable: throw CuratedElevationFailure.unreachable
        }
    }

    /// The squares of `squares` this device holds. One missing from the answer
    /// is one to fetch. Reads the disk and asks nobody.
    func held(_ squares: [ElevationSquare]) -> [ElevationSquare: ElevationSquareFile?] {
        let names = squares.map(ElevationSquareGrid.recordName(for:))
        return Self.files(of: squares, named: names, in: reader.held(names))
    }

    private static func files(
        of squares: [ElevationSquare],
        named names: [String],
        in reading: SquareReader<ElevationSquareFile?>.Reading
    ) -> [ElevationSquare: ElevationSquareFile?] {
        zip(squares, names).reduce(into: [:]) { read, square in
            if let file = reading.files[square.1] { read[square.0] = .some(file) }
        }
    }

    /// A file of another size would put its heights on the wrong posts.
    private static func file(named name: String, decoding bytes: Data) throws -> ElevationSquareFile? {
        let file = try ElevationSquareFile(decoding: bytes)
        guard let square = ElevationSquareGrid.square(named: name),
              file.rows == ElevationSquareGrid.rowsPerSquare,
              file.columns == ElevationSquareGrid.columnsPerSquare(row: square.row)
        else { throw PackedFileError.corrupt }
        return file
    }
}
