//
//  TileNetworkPolicy.swift
//  OpenHikes
//
//  Whether a tile may use the network, by whether anyone is waiting for it.
//  AGENTS.md has the table, under *Energy policies in force*. A tile the map is
//  drawing is refused only offline and in Low Data Mode, where the user has
//  said so for that network. What is fetched ahead of need is refused on
//  cellular, in Low Power Mode and under thermal pressure too.
//
//  There is no setting: the hiker would have to choose the right answer before
//  the walk.
//

import Foundation

nonisolated enum TileFetchPurpose: String, Sendable {
    /// The map is trying to draw this tile now, and refusing shows a blank
    /// square.
    case interactive = "interactive"
    /// Ahead of need: an area of *Offline Maps*, or the trail-graph regions
    /// around a recording's own.
    case speculative = "speculative"
}

nonisolated struct TileNetworkConditions: Equatable, Sendable {
    /// `NWPath.status == .satisfied`.
    var isOnline = true
    /// `NWPath.isExpensive`: cellular or a hotspot.
    var isExpensive = false
    /// `NWPath.isConstrained`: Low Data Mode is on for this network.
    var isConstrained = false
}

nonisolated enum TileNetworkDecision: Equatable, Sendable {
    case allowed
    /// Carries a short, stable reason for the log, or a tile that never loads
    /// says nothing about why.
    case denied(String)

    var isAllowed: Bool { self == .allowed }

    var reason: String? {
        switch self {
        case .allowed: nil
        case .denied(let reason): reason
        }
    }
}

nonisolated enum TileNetworkPolicy {
    static func decide(
        _ purpose: TileFetchPurpose,
        conditions: TileNetworkConditions,
        power: PowerState = .current
    ) -> TileNetworkDecision {
        guard conditions.isOnline else { return .denied("offline") }
        // The only condition that reaches interactive traffic, because the user
        // has asked for it, network by network.
        if conditions.isConstrained { return .denied("low-data-mode") }
        guard purpose == .speculative else { return .allowed }
        if power.isLowPowerModeEnabled { return .denied("low-power-mode") }
        if RecordingEnergyPolicy.conserves(power.thermalState) { return .denied("thermal") }
        if conditions.isExpensive { return .denied("cellular-speculative") }
        return .allowed
    }
}
