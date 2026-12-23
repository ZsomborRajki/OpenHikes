//
//  JunctionVoice.swift
//  OpenHikes
//
//  The voice junction warnings are spoken in.
//
//  The session is `.playback` in the `.voicePrompt` mode, which ducks other
//  audio and interrupts spoken audio such as a podcast, and it is let go once
//  the sentence is said so that what was playing comes back up. `.playback`
//  is also what speaks with the ring switch on silent and what lets a
//  sentence start with the app in the background, for which alone the app
//  declares the `audio` background mode.
//
//  The voice is the language's the app is running in, not the device's: the
//  sentence is the app's own words.
//

import AVFoundation
import Foundation
import os

/// A seam, so a hosted test never takes the audio session.
@MainActor
protocol JunctionSpeaking: AnyObject {
    func speak(_ sentence: String)
    /// For a walk that has paused or ended.
    func stopSpeaking()
}

/// For a launch that must say nothing aloud.
@MainActor
final class SilentJunctionVoice: JunctionSpeaking {
    func speak(_: String) { /* nobody listening */ }
    func stopSpeaking() { /* nothing said */ }
}

#if os(iOS)
@MainActor
final class SystemJunctionVoice: NSObject, JunctionSpeaking {
    private static let logger = Logger(subsystem: "OpenHikes", category: "JunctionVoice")

    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ sentence: String) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback,
                mode: .voicePrompt,
                options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers]
            )
            try session.setActive(true)
        } catch {
            // Said anyway: a warning heard without ducking beats none.
            Self.logger.error("Audio session refused: \(error.localizedDescription, privacy: .public)")
        }
        let utterance = AVSpeechUtterance(string: sentence)
        utterance.voice = AVSpeechSynthesisVoice(language: Self.language)
        synthesizer.speak(utterance)
    }

    func stopSpeaking() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    private static var language: String? {
        Bundle.main.preferredLocalizations.first
    }

    /// Lets the session go once nothing more is queued.
    private func finishedSentence() {
        guard !synthesizer.isSpeaking else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            Self.logger.debug("Audio session kept: \(error.localizedDescription, privacy: .public)")
        }
    }
}

extension SystemJunctionVoice: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) {
        onMainActor { [weak self] in self?.finishedSentence() }
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didCancel _: AVSpeechUtterance) {
        onMainActor { [weak self] in self?.finishedSentence() }
    }
}
#endif
