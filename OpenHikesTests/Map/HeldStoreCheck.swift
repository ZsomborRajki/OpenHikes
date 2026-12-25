//
//  HeldStoreCheck.swift
//  OpenHikesTests
//

@testable import OpenHikes

/// ``SelectedLineStoreWatch``'s look at the store's history, held at its start
/// while ``gate`` is closed, so that something can happen while the check is in
/// flight. The gate starts open: the check a follow starts with goes through.
nonisolated struct HeldStoreCheck {
    let gate = TestGate(isOpen: true)

    func making(_ request: StoreHistoryCheck.Request) async -> StoreHistoryCheck.Answer {
        await gate.wait()
        return await StoreHistoryCheck.answer(request)
    }
}
