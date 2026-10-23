import AppKit
import KeyboardShortcuts
import XCTest
@testable import MouthKeyboard

@MainActor
final class NativeScreenshotServiceTests: XCTestCase {
    /// Drives the service with fake trust, pasteboard, monitors and time.
    private final class Harness {
        var trusted = true
        var changeCount = 0
        var posts = 0
        var escape: (@MainActor () -> Void)?
        var mouseUp: (@MainActor () -> Void)?
        var monitorsInstalled = 0
        var monitorsRemoved = 0
        private var timers: [(id: Int, delay: TimeInterval, action: @MainActor () -> Void)] = []
        private var nextID = 0

        var activeTimerCount: Int { timers.count }

        lazy var environment = NativeScreenshotEnvironment(
            isTrusted: { [unowned self] in trusted },
            postShortcut: { [unowned self] in posts += 1 },
            changeCount: { [unowned self] in changeCount },
            installMonitors: { [unowned self] onEscape, onMouseUp in
                monitorsInstalled += 1
                escape = onEscape
                mouseUp = onMouseUp
                return { [unowned self] in monitorsRemoved += 1 }
            },
            schedule: { [unowned self] delay, action in
                let id = nextID
                nextID += 1
                timers.append((id, delay, action))
                return { [unowned self] in timers.removeAll { $0.id == id } }
            }
        )

        /// Fires every pending timer whose delay is at most `delay`.
        @MainActor func fire(upTo delay: TimeInterval) {
            let due = timers.filter { $0.delay <= delay }
            timers.removeAll { entry in due.contains { $0.id == entry.id } }
            due.forEach { $0.action() }
        }
    }

    func testStartPostsShortcutWhenTrusted() throws {
        let h = Harness()
        let service = NativeScreenshotService(environment: h.environment)
        try service.start(onCompletion: {})
        XCTAssertEqual(h.posts, 1)
        service.cancel()
    }

    func testUntrustedThrowsAndDoesNotPost() {
        let h = Harness()
        h.trusted = false
        let service = NativeScreenshotService(environment: h.environment)
        XCTAssertThrowsError(try service.start(onCompletion: {})) { error in
            XCTAssertTrue(error is ScreenshotCaptureError)
        }
        XCTAssertEqual(h.posts, 0)
        XCTAssertEqual(h.monitorsInstalled, 0)
    }

    func testCompletesOnceOnClipboardChangeAndTearsDown() throws {
        let h = Harness()
        var completed = 0
        let service = NativeScreenshotService(environment: h.environment)
        try service.start { completed += 1 }
        h.fire(upTo: NativeScreenshotService.pollInterval)
        XCTAssertEqual(completed, 0, "No clipboard change yet")
        h.changeCount += 1
        h.fire(upTo: NativeScreenshotService.pollInterval)
        h.fire(upTo: 1000)
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(h.monitorsRemoved, 1)
        XCTAssertEqual(h.activeTimerCount, 0)
    }

    func testEscapeCompletes() throws {
        let h = Harness()
        var completed = 0
        let service = NativeScreenshotService(environment: h.environment)
        try service.start { completed += 1 }
        h.escape?()
        h.escape?()
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(h.monitorsRemoved, 1)
        XCTAssertEqual(h.activeTimerCount, 0)
    }

    func testMouseUpWithoutClipboardChangeCompletesAfterGrace() throws {
        let h = Harness()
        var completed = 0
        let service = NativeScreenshotService(environment: h.environment)
        try service.start { completed += 1 }
        h.mouseUp?()
        h.fire(upTo: NativeScreenshotService.pollInterval)
        XCTAssertEqual(completed, 0, "Grace period has not elapsed")
        h.fire(upTo: NativeScreenshotService.mouseUpGrace)
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(h.activeTimerCount, 0)
    }

    func testMouseUpFollowedByClipboardChangeCompletesOnce() throws {
        let h = Harness()
        var completed = 0
        let service = NativeScreenshotService(environment: h.environment)
        try service.start { completed += 1 }
        h.mouseUp?()
        h.changeCount += 1
        h.fire(upTo: NativeScreenshotService.pollInterval)
        h.fire(upTo: 1000)
        XCTAssertEqual(completed, 1)
    }

    func testBackstopTimeoutCompletes() throws {
        let h = Harness()
        var completed = 0
        let service = NativeScreenshotService(environment: h.environment)
        try service.start { completed += 1 }
        h.fire(upTo: NativeScreenshotService.backstopTimeout)
        XCTAssertEqual(completed, 1)
    }

    func testCancelStopsWithoutCompleting() throws {
        let h = Harness()
        var completed = 0
        let service = NativeScreenshotService(environment: h.environment)
        try service.start { completed += 1 }
        service.cancel()
        h.changeCount += 1
        h.fire(upTo: 1000)
        h.escape?()
        XCTAssertEqual(completed, 0)
        XCTAssertEqual(h.monitorsRemoved, 1)
        XCTAssertEqual(h.activeTimerCount, 0)
        try service.start { completed += 1 }
        XCTAssertEqual(h.posts, 2, "A cancelled capture can be started again")
        service.cancel()
    }

    func testSecondStartWhileActiveIsIgnored() throws {
        let h = Harness()
        let service = NativeScreenshotService(environment: h.environment)
        try service.start(onCompletion: {})
        try service.start(onCompletion: {})
        XCTAssertEqual(h.posts, 1)
        XCTAssertEqual(h.monitorsInstalled, 1)
        service.cancel()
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
