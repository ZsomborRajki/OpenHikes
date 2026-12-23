//
//  HikeActivityAttributes+ActivityKit.swift
//  OpenHikesShared
//
//  Apart from the payload because `ActivityAttributes` is
//  `@available(macOS, unavailable)`, and `swift test` compiles this package for
//  macOS. `#if os(iOS)` and not `canImport(ActivityKit)`: the framework can be
//  imported on macOS, and the protocol inside it still cannot be used.
//

#if os(iOS)
import ActivityKit

extension HikeActivityAttributes: ActivityAttributes {}
#endif
