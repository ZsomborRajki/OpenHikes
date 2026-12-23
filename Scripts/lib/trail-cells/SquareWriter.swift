//
//  SquareWriter.swift
//  trail-cells
//
//  The step every build of squares ends in: each square's file written into
//  `cells/`, and the line the build's manifest lists it with. A build keeps
//  its own loop and its own summary.
//

import CryptoKit
import Foundation

/// The file a square is written as.
protocol SquareFile {
    /// The whole file, packed.
    func encoded() -> Data
    /// The body alone, unpacked, which a square's digest is taken over: see
    /// `TrailCellFile.encodedBody()`.
    func encodedBody() -> Data
}

extension TrailCellFile: SquareFile {}
extension RouteSquareFile: SquareFile {}
extension PlaceSquareFile: SquareFile {}
extension TrailGraphSquareFile: SquareFile {}

struct SquareWriter {
    /// The build's directory, or the one it is staged in.
    let directory: URL
    private var written: [BuildManifest.Cell] = []
    private(set) var bytes = 0
    /// The largest square so far, the first of any that are as large.
    private(set) var largest: BuildManifest.Cell?

    init(directory: URL) {
        self.directory = directory
    }

    /// Every square written, by name, as a manifest lists them.
    var cells: [BuildManifest.Cell] { written.sorted { $0.name < $1.name } }

    /// Writes one square, and answers what the manifest says of it. One past
    /// what an asset upload takes is not written, and throws
    /// `BuildError.cellTooLarge`.
    ///
    /// - Parameter items: How many routes, places or trails it holds.
    @discardableResult
    mutating func write(_ file: some SquareFile, named name: String, items: Int) throws -> BuildManifest.Cell {
        let encoded = file.encoded()
        guard encoded.count <= TrailCellBuild.maximumCellBytes else {
            throw BuildError.cellTooLarge(name: name, bytes: encoded.count)
        }
        try encoded.write(to: BuildManifest.cellFile(named: name, in: directory), options: .atomic)
        let digest = SHA256.hash(data: file.encodedBody()).map { String(format: "%02x", $0) }.joined()
        let cell = BuildManifest.Cell(name: name, digest: digest, bytes: encoded.count, routes: items)
        written.append(cell)
        bytes += cell.bytes
        if cell.bytes > largest?.bytes ?? 0 { largest = cell }
        return cell
    }
}
