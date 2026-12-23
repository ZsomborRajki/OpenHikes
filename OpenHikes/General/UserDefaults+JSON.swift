//
//  UserDefaults+JSON.swift
//  OpenHikes
//

import Foundation
import os

/// One small value kept as JSON under one key.
///
/// The log names the key and the error's type alone, because an
/// `EncodingError` or a `DecodingError` describes itself with the value it
/// failed on, which can be a place, a hike's name or an author's id.
nonisolated extension UserDefaults {
    private static let jsonLogger = Logger(subsystem: "OpenHikes", category: "Defaults")

    /// The value under `key`, or `nil` when there is none or it cannot be
    /// read. One that cannot be read is logged and left where it is.
    func json<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
        guard let data = data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            Self.jsonLogger.error(
                "Could not read \(key, privacy: .public): \(Self.typeName(of: error), privacy: .public)"
            )
            return nil
        }
    }

    /// Writes `value` under `key`. A failure is logged and leaves what was
    /// there.
    func setJSON(_ value: some Encodable, forKey key: String) {
        do {
            set(try JSONEncoder().encode(value), forKey: key)
        } catch {
            Self.jsonLogger.error(
                "Could not store \(key, privacy: .public): \(Self.typeName(of: error), privacy: .public)"
            )
        }
    }

    private static func typeName(of error: any Error) -> String {
        String(describing: type(of: error))
    }
}
