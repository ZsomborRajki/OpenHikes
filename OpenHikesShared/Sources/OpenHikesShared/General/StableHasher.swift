//
//  StableHasher.swift
//  OpenHikesShared
//
//  A hash that means the same thing in every process on every device, which
//  `Hasher`, seeded per process, does not. FNV-1a, and not a cryptographic
//  hash.
//

import Foundation

/// FNV-1a, 64-bit, with the wrapping arithmetic the algorithm asks for.
public struct StableHasher: Sendable {
    private static let offsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325
    private static let prime: UInt64 = 0x0000_0100_0000_01b3

    public private(set) var value: UInt64 = Self.offsetBasis

    public init() {
        // Starts from the offset basis, which is what `value` begins as.
    }

    public mutating func combine(bytes: some Sequence<UInt8>) {
        for byte in bytes {
            value = (value ^ UInt64(byte)) &* Self.prime
        }
    }

    public mutating func combine(_ string: String) {
        combine(bytes: string.utf8)
    }

    /// The value's bit pattern, little-endian, so the same `Double` is the
    /// same eight bytes on every device this runs on.
    public mutating func combine(_ double: Double) {
        withUnsafeBytes(of: double.bitPattern.littleEndian) { combine(bytes: $0) }
    }

    public mutating func combine(_ uuid: UUID) {
        withUnsafeBytes(of: uuid.uuid) { combine(bytes: $0) }
    }

    /// The hash of one string, for the callers that have nothing else to mix.
    public static func hash(_ string: String) -> UInt64 {
        var hasher = Self()
        hasher.combine(string)
        return hasher.value
    }
}
