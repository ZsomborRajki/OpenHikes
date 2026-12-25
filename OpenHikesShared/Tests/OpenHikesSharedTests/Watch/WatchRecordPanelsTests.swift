//
//  WatchRecordPanelsTests.swift
//  OpenHikesSharedTests
//

import OpenHikesShared
import Testing

@Suite("What the watch's Record screen shows")
struct WatchRecordPanelsTests {
    @Test("while the phone records, a walk not kept yet stands under it, without the Continue it would refuse")
    func unkeptWalkStandsUnderThePhones() {
        let panels = WatchRecordPanels(isPhoneRecording: true, isWatchRecording: false, holdsUnkeptWalk: true)
        #expect(panels.showsPhone)
        #expect(panels.showsWatch)
        #expect(!panels.offersContinue)
    }

    @Test("while the phone records, an idle watch offers nothing of its own")
    func phoneStandsAloneOverAnIdleWatch() {
        let panels = WatchRecordPanels(isPhoneRecording: true, isWatchRecording: false, holdsUnkeptWalk: false)
        #expect(panels.showsPhone)
        #expect(!panels.showsWatch)
    }

    @Test("the watch's own recording has the screen to itself, whatever the phone does", arguments: [true, false])
    func watchRecordingStandsAlone(isPhoneRecording: Bool) {
        let panels = WatchRecordPanels(
            isPhoneRecording: isPhoneRecording,
            isWatchRecording: true,
            holdsUnkeptWalk: false
        )
        #expect(!panels.showsPhone)
        #expect(panels.showsWatch)
    }

    @Test("with no phone recording the watch's panel is all there is, Continue with it", arguments: [true, false])
    func watchStandsAloneWithoutThePhone(holdsUnkeptWalk: Bool) {
        let panels = WatchRecordPanels(
            isPhoneRecording: false,
            isWatchRecording: false,
            holdsUnkeptWalk: holdsUnkeptWalk
        )
        #expect(!panels.showsPhone)
        #expect(panels.showsWatch)
        #expect(panels.offersContinue)
    }
}
