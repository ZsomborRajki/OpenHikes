//
//  SharedStoreDiagnostics.swift
//  OpenHikesShared
//
//  Where a refused App Group payload says so: otherwise the widget draws its
//  placeholder while the app believes it published. Not `#if DEBUG`, because a
//  blank widget is reported from a Release build.
//

import Foundation
import OSLog

/// A payload `SharedStore` declined to hand back, and why.
enum SharedStoreDiagnostic: Sendable, Equatable {
    /// The bytes are present but this build cannot read them, as after a
    /// non-optional key was renamed, retyped or removed. `detail` names the
    /// key and its coding path.
    case decodeFailed(file: String, detail: String)
    /// The bytes announce a version this build does not understand.
    case unsupportedSchemaVersion(file: String, found: Int, supported: Int)

    var summary: String {
        switch self {
        case let .decodeFailed(file, detail):
            "\(file) could not be decoded: \(detail)"
        case let .unsupportedSchemaVersion(file, found, supported):
            "\(file) uses unsupported schema v\(found); this build reads v\(supported)"
        }
    }
}

enum SharedStoreDiagnostics {
    /// A test seam, because `OSLogStore` cannot be read back from an unsigned
    /// SwiftPM test process. The log is still written, so a test cannot pass
    /// by silencing it.
    ///
    /// In a struct for the reason ``SharedStore/ContainerOverride`` is.
    struct Sink: Sendable {
        let receive: @Sendable (SharedStoreDiagnostic) -> Void

        // periphery:ignore - exercised by `OpenHikesShared/Tests`, a SwiftPM
        // target the Xcode scheme this scan builds does not contain.
        init(_ receive: @escaping @Sendable (SharedStoreDiagnostic) -> Void) {
            self.receive = receive
        }
    }

    @TaskLocal static var sink: Sink?

    private static let logger = Logger(subsystem: "OpenHikes", category: "SharedStore")

    static func report(_ diagnostic: SharedStoreDiagnostic) {
        // `.public`, to be readable in Console on a device that is not
        // attached to Xcode. Everything interpolated is a file name, a coding
        // key or a type name, never anything the hiker owns.
        logger.error("\(diagnostic.summary, privacy: .public)")
        sink?.receive(diagnostic)
    }

    /// `DecodingError.localizedDescription` is one sentence for every case.
    /// This names the key, so the next person knows what was renamed.
    static func describe(_ error: any Error) -> String {
        guard let decoding = error as? DecodingError else { return "\(error)" }
        switch decoding {
        case let .dataCorrupted(context):
            return "malformed at \(path(context)): \(context.debugDescription)"
        case let .keyNotFound(key, context):
            return "missing key '\(key.stringValue)' at \(path(context))"
        case let .typeMismatch(type, context):
            return "wrong type at \(path(context)): expected \(type)"
        case let .valueNotFound(type, context):
            return "null where \(type) was required, at \(path(context))"
        @unknown default:
            return "\(decoding)"
        }
    }

    private static func path(_ context: DecodingError.Context) -> String {
        let path = context.codingPath.map(\.stringValue).joined(separator: ".")
        return path.isEmpty ? "root" : path
    }
}
