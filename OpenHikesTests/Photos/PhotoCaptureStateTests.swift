//
//  PhotoCaptureStateTests.swift
//  OpenHikesTests
//
//  What each answer about the camera puts on screen, and how often it writes
//  the state: every write redraws the screen that holds it.
//

@testable import OpenHikes
import PhotosUI
import SwiftUI
import Testing

@MainActor
@Suite("Photo capture state")
struct PhotoCaptureStateTests {
    /// The state as a screen holds it, with its writes counted.
    private final class Screen {
        private(set) var writes = 0
        private(set) var state = PhotoCaptureState()

        var binding: Binding<PhotoCaptureState> {
            Binding(
                get: { self.state },
                set: { state in
                    self.state = state
                    self.writes += 1
                }
            )
        }
    }

    @Test("a granted camera is presented")
    func grantedOpensTheCamera() {
        let screen = Screen()
        screen.binding.openCamera(.granted)

        #expect(screen.state.showCamera)
        #expect(!screen.state.cameraAccessDenied)
        #expect(screen.writes == 1)
    }

    @Test("a refused camera raises the alert that offers Settings")
    func deniedRaisesTheAlert() {
        let screen = Screen()
        screen.binding.openCamera(.denied)

        #expect(!screen.state.showCamera)
        #expect(screen.state.cameraAccessDenied)
        #expect(screen.writes == 1)
    }

    @Test("no camera says nothing and writes nothing")
    func unavailableWritesNothing() {
        let screen = Screen()
        screen.binding.openCamera(.unavailable)

        #expect(!screen.state.showCamera)
        #expect(!screen.state.cameraAccessDenied)
        #expect(screen.writes == 0)
    }

    @Test("the library opens with nothing chosen, in one write")
    func theLibraryOpensEmpty() {
        let screen = Screen()
        screen.binding.wrappedValue.pickedPhotos = [PhotosPickerItem(itemIdentifier: "asset-7")]
        let before = screen.writes
        screen.binding.wrappedValue.openLibrary()

        #expect(screen.state.showLibraryPicker)
        #expect(screen.state.pickedPhotos.isEmpty)
        #expect(screen.writes == before + 1)
    }
}
