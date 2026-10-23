import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

enum ScreenshotCaptureError: LocalizedError {
    case accessibilityRequired

    var errorDescription: String? {
        "Allow Mouth Keyboard in System Settings → Privacy & Security → Accessibility (the same permission auto-paste uses), then try Screenshot again. Voice dictation does not require this permission."
    }
}

/// Starts the system's own region screenshot by synthesizing Cmd+Ctrl+Shift+4
/// ("Copy picture of selected area to the clipboard"). macOS draws the UI and
/// does the capture, so no Screen Recording permission is needed — only the
/// Accessibility permission already used to post auto-paste key events.
///
/// There is no process to wait on, so completion is inferred: the pasteboard
/// changes, Escape is pressed, a mouse-up arrives with no clipboard change
/// within a short grace period (aborted selection), or a backstop times out.
@MainActor
protocol NativeScreenshotCapturing: AnyObject {
    func start(onCompletion: @escaping @MainActor () -> Void) throws
    func cancel()
}

/// Injection points so the service is testable without real events or time.
struct NativeScreenshotEnvironment {
    var isTrusted: () -> Bool
    var postShortcut: () -> Void
    var changeCount: () -> Int
    /// Installs global Escape / left-mouse-up monitors; returns a remover.
    var installMonitors: (
        _ onEscape: @escaping @MainActor () -> Void,
        _ onMouseUp: @escaping @MainActor () -> Void
    ) -> () -> Void
    /// Runs the action once after the delay on the main actor; returns a canceller.
    var schedule: (_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> () -> Void

    static let live = Self(
        isTrusted: { AXIsProcessTrusted() },
        postShortcut: {
            // Cmd+Ctrl+Shift+4, mirroring PasteService's synthetic key events.
            guard let source = CGEventSource(stateID: .combinedSessionState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_4), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_4), keyDown: false)
            else {
                NSLog("MouthKeyboard: Synthetic screenshot shortcut failure (could not create key events).")
                return
            }
            let flags: CGEventFlags = [.maskCommand, .maskControl, .maskShift]
            down.flags = flags
            up.flags = flags
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        },
        changeCount: { NSPasteboard.general.changeCount },
        installMonitors: { onEscape, onMouseUp in
            let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseUp]) { event in
                // Global monitor handlers are delivered on the main thread.
                MainActor.assumeIsolated {
                    if event.type == .keyDown, event.keyCode == 53 {
                        onEscape()
                    } else if event.type == .leftMouseUp {
                        onMouseUp()
                    }
                }
            }
            return { if let monitor { NSEvent.removeMonitor(monitor) } }
        },
        schedule: { delay, action in
            let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
                MainActor.assumeIsolated { action() }
            }
            return { timer.invalidate() }
        }
    )
}

@MainActor
final class NativeScreenshotService: NativeScreenshotCapturing {
    static let pollInterval: TimeInterval = 0.1
    static let mouseUpGrace: TimeInterval = 2
    static let backstopTimeout: TimeInterval = 60

    private let environment: NativeScreenshotEnvironment
    private var completion: (@MainActor () -> Void)?
    private var baselineChangeCount = 0
    private var removeMonitors: (() -> Void)?
    private var cancelPoll: (() -> Void)?
    private var cancelGrace: (() -> Void)?
    private var cancelBackstop: (() -> Void)?

    init(environment: NativeScreenshotEnvironment = .live) {
        self.environment = environment
    }

    func start(onCompletion: @escaping @MainActor () -> Void) throws {
        guard completion == nil else { return }
        guard environment.isTrusted() else {
            throw ScreenshotCaptureError.accessibilityRequired
        }
        completion = onCompletion
        baselineChangeCount = environment.changeCount()
        removeMonitors = environment.installMonitors(
            { [weak self] in self?.finish() },
            { [weak self] in self?.mouseWasReleased() }
        )
        cancelBackstop = environment.schedule(Self.backstopTimeout) { [weak self] in self?.finish() }
        schedulePoll()
        environment.postShortcut()
    }

    func cancel() {
        completion = nil
        tearDown()
    }

    private func schedulePoll() {
        cancelPoll = environment.schedule(Self.pollInterval) { [weak self] in
            guard let self, self.completion != nil else { return }
            if self.environment.changeCount() != self.baselineChangeCount {
                self.finish()
            } else {
                self.schedulePoll()
            }
        }
    }

    /// A release with no clipboard change soon after means a click or aborted
    /// selection; a real capture changes the pasteboard and finishes first.
    private func mouseWasReleased() {
        guard completion != nil, cancelGrace == nil else { return }
        cancelGrace = environment.schedule(Self.mouseUpGrace) { [weak self] in self?.finish() }
    }

    private func finish() {
        guard let callback = completion else { return }
        completion = nil
        tearDown()
        callback()
    }

    private func tearDown() {
        removeMonitors?()
        cancelPoll?()
        cancelGrace?()
        cancelBackstop?()
        removeMonitors = nil
        cancelPoll = nil
        cancelGrace = nil
        cancelBackstop = nil
    }
}
