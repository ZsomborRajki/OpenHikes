//
//  ElevationMosaic.swift
//  OpenHikes
//
//  Copernicus' posts under one map tile, out of however many elevation
//  squares hold them (``ElevationSquareGrid``), as one grid a height can be
//  read from without asking which square: what ``ReliefHeights`` samples a
//  tile's relief from, a quarter of a million times a tile.
//
//  A row of posts is kept at its own band's spacing, because the rows of one
//  tile can be in two bands, and a tile's margin can run past the
//  antimeridian, where the posts wrap round.
//

import Foundation

/// Copernicus' posts under one tile, out of however many squares hold them,
/// as one grid a height can be read from without asking which square.
nonisolated struct ElevationMosaic: Sendable {
    /// The posts a tile's samples are read from.
    struct Span: Sendable {
        /// Rows of posts, counted from the North Pole.
        let rows: ClosedRange<Int>
        /// The longitudes the samples run between, in degrees: beyond ±180°
        /// where the tile's margin crosses the antimeridian.
        let west: Double
        let east: Double

        init(_ frame: ReliefHeights.Frame) {
            let north = frame.latitude(ofRow: 0, offset: 0)
            let south = frame.latitude(ofRow: frame.width - 1, offset: 1)
            let last = ElevationSquareGrid.postRowCount - 1
            let perDegree = Double(ElevationSquareGrid.postsPerDegreeOfLatitude)
            let first = Int(((ElevationMosaic.quarterTurn - north) * perDegree).rounded(.down))
            let final = Int(((ElevationMosaic.quarterTurn - south) * perDegree).rounded(.down)) + 1
            rows = min(max(first, 0), last)...min(max(final, 0), last)
            west = frame.longitude(ofColumn: 0, offset: 0)
            east = frame.longitude(ofColumn: frame.width - 1, offset: 1)
        }

        /// The columns of posts row `row` needs, at its band's spacing:
        /// counted east from the antimeridian, and running on past it either
        /// way.
        func columns(ofRow row: Int) -> (perDegree: Int, range: ClosedRange<Int>) {
            let perDegree = ElevationSquareGrid.postsPerDegreeOfLongitude(
                tileSouth: ElevationSquareGrid.tileSouth(ofPostRow: row)
            )
            let first = Int(((west + ElevationMosaic.halfTurn) * Double(perDegree)).rounded(.down))
            let last = Int(((east + ElevationMosaic.halfTurn) * Double(perDegree)).rounded(.down)) + 1
            return (perDegree, first...last)
        }

        /// The squares that hold the posts.
        var squares: [ElevationSquare] {
            var found: Set<ElevationSquare> = []
            let perSquare = ElevationSquareGrid.rowsPerSquare
            for squareRow in (rows.lowerBound / perSquare)...(rows.upperBound / perSquare) {
                // The posts of one square's rows are all in one band.
                let columns = columns(ofRow: max(squareRow * perSquare, rows.lowerBound))
                let width = ElevationSquareGrid.columnsPerSquare(row: squareRow)
                let first = Int((Double(columns.range.lowerBound) / Double(width)).rounded(.down))
                let last = Int((Double(columns.range.upperBound) / Double(width)).rounded(.down))
                for column in first...last {
                    found.insert(ElevationSquare(
                        row: squareRow,
                        column: ElevationMosaic.wrapped(column, to: ElevationSquareGrid.columnCount)
                    ))
                }
            }
            return found.sorted { ($0.row, $0.column) < ($1.row, $1.column) }
        }
    }

    /// What `squares` holds for one square of the span.
    private enum Square: Equatable {
        case file(ElevationSquareFile)
        /// The archive has no tile there: sea, at sea level.
        case sea
        /// Not among the squares handed in.
        case missing

        init(_ square: ElevationSquareFile??) {
            switch square {
            case let .some(.some(file)): self = .file(file)
            case .some(.none): self = .sea
            case .none: self = .missing
            }
        }
    }

    private struct Row {
        let perDegree: Int
        let firstColumn: Int
        let count: Int
        let offset: Int
    }

    private let firstRow: Int
    private let rows: [Row]
    /// Every row's posts, one after another: metres, `nan` for none.
    private let posts: [Float]

    static let quarterTurn: Double = 90
    static let halfTurn: Double = 180

    static func wrapped(_ value: Int, to count: Int) -> Int {
        ((value % count) + count) % count
    }

    /// The posts of `span`, read out of `squares`; `nil` when one of the
    /// squares that hold them is not there, unless `leavingMissingUnknown`,
    /// which reads such a square's posts as ground with no height.
    init?(
        _ span: Span,
        squares: [ElevationSquare: ElevationSquareFile?],
        leavingMissingUnknown: Bool = false
    ) {
        var lines: [Row] = []
        var heights: [Float] = []
        let perSquare = ElevationSquareGrid.rowsPerSquare
        for row in span.rows {
            let columns = span.columns(ofRow: row)
            let squareRow = row / perSquare
            let width = ElevationSquareGrid.columnsPerSquare(row: squareRow)
            let around = columns.perDegree * Int(2 * Self.halfTurn)
            lines.append(Row(
                perDegree: columns.perDegree,
                firstColumn: columns.range.lowerBound,
                count: columns.range.count,
                offset: heights.count
            ))
            var held: (column: Int, square: Square)?
            for column in columns.range {
                let wrapped = Self.wrapped(column, to: around)
                let squareColumn = wrapped / width
                if held?.column != squareColumn {
                    let square = Square(squares[ElevationSquare(row: squareRow, column: squareColumn)])
                    guard square != .missing || leavingMissingUnknown else { return nil }
                    held = (squareColumn, square)
                }
                let file: ElevationSquareFile
                switch held?.square {
                case let .file(read):
                    file = read
                case .sea:
                    heights.append(0)
                    continue
                case .missing, nil:
                    heights.append(.nan)
                    continue
                }
                let height = file.heights[(row % perSquare) * width + wrapped % width]
                heights.append(height == ElevationSquareFile.unknown ? .nan : Float(height))
            }
        }
        firstRow = span.rows.lowerBound
        rows = lines
        posts = heights
    }

    /// The height at each of `longitudes` along one parallel: the plane
    /// through the four posts around each, as ``ElevationSquareGrid`` reads
    /// one.
    func heights(atLatitude latitude: Double, longitudes: [Double]) -> [Float] {
        let position = (Self.quarterTurn - latitude) * Double(ElevationSquareGrid.postsPerDegreeOfLatitude)
        let upper = min(max(Int(position.rounded(.down)) - firstRow, 0), rows.count - 1)
        let lower = min(upper + 1, rows.count - 1)
        let southward = Float(min(max(position - Double(upper + firstRow), 0), 1))
        let north = heights(along: rows[upper], longitudes: longitudes)
        guard lower != upper, southward > 0 else { return north }
        let south = heights(along: rows[lower], longitudes: longitudes)
        return zip(north, south).map { $0 + ($1 - $0) * southward }
    }

    private func heights(along row: Row, longitudes: [Double]) -> [Float] {
        let last = row.count - 1
        return posts.withUnsafeBufferPointer { posts in
            longitudes.map { longitude in
                let position = (longitude + Self.halfTurn) * Double(row.perDegree) - Double(row.firstColumn)
                let west = min(max(Int(position.rounded(.down)), 0), last)
                let east = min(west + 1, last)
                let eastward = Float(min(max(position - Double(west), 0), 1))
                let left = posts[row.offset + west]
                return left + (posts[row.offset + east] - left) * eastward
            }
        }
    }
}
