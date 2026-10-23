import AppKit
import KeyboardShortcuts
import XCTest
@testable import MouthKeyboard

@MainActor
final class NativeScreenshotServiceTests: XCTestCase {
    private func makeAuthorizedService(launch: @escaping (Process) throws -> Void) -> NativeScreenshotService {
        NativeScreenshotService(permission: ScreenshotPermissionService(
            isAuthorized: { true },
            requestAccess: { XCTFail("Already authorized capture must not request permission"); return false }
        ), launch: launch)
    }

    func testDeniedPermissionNeverLaunchesNativeCapture() {
        var requests = 0
        var launches = 0
        let service = NativeScreenshotService(permission: ScreenshotPermissionService(
            isAuthorized: { false },
            requestAccess: { requests += 1; return false }
        ), launch: { _ in launches += 1 })
        XCTAssertThrowsError(try service.start(onCompletion: {})) { error in
            XCTAssertTrue(error is ScreenshotCaptureError)
        }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(launches, 0, "Do not produce a second system error by launching without access")
    }

    func testPermissionGrantLaunchesCaptureAndDeniedAttemptCanBeRetried() throws {
        var authorized = false
        var requests = 0
        var launches = 0
        let service = NativeScreenshotService(permission: ScreenshotPermissionService(
            isAuthorized: { authorized },
            requestAccess: { requests += 1; return authorized }
        ), launch: { _ in launches += 1 })
        XCTAssertThrowsError(try service.start(onCompletion: {}))
        authorized = true
        try service.start(onCompletion: {})
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(launches, 1)
        service.cancel()
    }

    func testPermissionGrantedByPromptCanStartCaptureImmediately() throws {
        var launches = 0
        let service = NativeScreenshotService(permission: ScreenshotPermissionService(
            isAuthorized: { false }, requestAccess: { true }
        ), launch: { _ in launches += 1 })
        try service.start(onCompletion: {})
        XCTAssertEqual(launches, 1)
        service.cancel()
    }

    func testLaunchUsesNativeRegionOnlyClipboardCaptureAndIgnoresSecondStart() throws {
        var launched: [Process] = []
        let service = makeAuthorizedService(launch: { launched.append($0) })
        try service.start(onCompletion: {})
        try service.start(onCompletion: {})
        XCTAssertEqual(launched.count, 1)
        XCTAssertEqual(launched.first?.executableURL?.path, "/usr/sbin/screencapture")
        XCTAssertEqual(launched.first?.arguments, ["-i", "-s", "-c", "-x", "-d"])
        service.cancel()
    }

    func testEscapeCompletionAllowsAnotherCaptureAndCancelledCallbackIsIgnored() async throws {
        var launched: [Process] = []
        var completed = 0
        let service = makeAuthorizedService(launch: { launched.append($0) })
        try service.start { completed += 1 }
        let first = try XCTUnwrap(launched.first)
        first.terminationHandler?(first) // Escape exits the native process too.
        await Task.yield()
        XCTAssertEqual(completed, 1)
        try service.start { completed += 1 }
        let second = launched[1]
        service.cancel()
        second.terminationHandler?(second)
        await Task.yield()
        XCTAssertEqual(completed, 1)
        try service.start { completed += 1 }
        XCTAssertEqual(launched.count, 3)
        service.cancel()
    }

    func testLaunchFailureDoesNotLeaveCaptureStuck() {
        var launches = 0
        let service = makeAuthorizedService(launch: { _ in
            launches += 1
            throw CocoaError(.executableNotLoadable)
        })
        XCTAssertThrowsError(try service.start(onCompletion: {}))
        XCTAssertThrowsError(try service.start(onCompletion: {}))
        XCTAssertEqual(launches, 2)
    }

    func testShortcutIsRegisteredOnlyWhileListeningAndRecordingAndNotAssigningKeys() {
        for listening in [false, true] {
            for recording in [false, true] {
                for suspended in [false, true] {
                    XCTAssertEqual(HotkeyService.screenshotShortcutShouldBeEnabled(
                        isListening: listening, isRecording: recording, isSuspended: suspended
                    ), listening && recording && !suspended)
                }
            }
        }
    }
}

@MainActor
final class StubNativeScreenshotService: NativeScreenshotCapturing {
    var startCount = 0
    var cancelCount = 0
    var launchError: Error?
    var completion: (@MainActor () -> Void)?

    func start(onCompletion: @escaping @MainActor () -> Void) throws {
        startCount += 1
        if let launchError { throw launchError }
        completion = onCompletion
    }

    func complete() {
        let callback = completion
        completion = nil
        callback?()
    }

    func cancel() {
        cancelCount += 1
        completion = nil
    }
}
