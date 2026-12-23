//
//  WatchStoredFile.swift
//  OpenHikesShared
//
//  The watch's own copies of what the phone sent it, read back off its disk
//  with the check ``WatchLink`` applies: a watch moved to another build must
//  not hand its screens a library or a trail in another format. A refusal reads
//  as no file, until the phone sends it again.
//
//  The queued walks are read by ``WatchWalkQueue``, with the same check, and a
//  refused one is kept, because it may be the only copy.
//
//  Typed and not generic, for the reason ``WatchLink`` gives.
//

import Foundation

public enum WatchStoredFile {
    public static func libraryDigest(from data: Data) throws(SharedPayloadReadFailure) -> WatchLibraryDigest {
        try WatchLibraryDigest.decodeCurrentFormat(from: data)
    }

    public static func trailPackage(from data: Data) throws(SharedPayloadReadFailure) -> WatchTrailPackage {
        try WatchTrailPackage.decodeCurrentFormat(from: data)
    }
}
