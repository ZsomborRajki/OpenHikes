//
//  ShowUnlessCancelledTests.swift
//  OpenHikesTests
//

@testable import OpenHikes
import Testing

@Suite("Show unless cancelled", .timeLimit(.minutes(1)))
struct ShowUnlessCancelledTests {
    /// Everything a view was handed, in order.
    private final class Shown {
        var answers: [String?] = []
    }

    /// A load off the main actor that takes no notice of a cancellation, as an
    /// image decode takes none.
    @concurrent
    private static func load(_ answer: String?, through gate: TestGate) async -> String? {
        await gate.wait()
        return answer
    }

    /// The older load hands over nothing at all, not even the `nil` of one that
    /// failed: drawn over the replacement, a spinner would stay too.
    @Test("a replacement's answer outlasts the cancelled load it replaced", arguments: ["older", nil])
    func replacementOutlastsTheLoadItReplaced(older: String?) async {
        let gate = TestGate()
        defer { gate.open() }
        let shown = Shown()

        let replaced = Task {
            showUnlessCancelled(await Self.load(older, through: gate)) { shown.answers.append($0) }
        }
        await settleDelegateHop(until: "the older load to be under way") { gate.isHolding }
        // What `.task(id:)` does when its id moves on: cancel, and start the
        // next without waiting for the last.
        replaced.cancel()
        showUnlessCancelled(await Self.load("newer", through: TestGate(isOpen: true))) { shown.answers.append($0) }
        gate.open()
        await replaced.value

        #expect(shown.answers == ["newer"])
    }
}
