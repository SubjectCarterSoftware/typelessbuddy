import AppKit
import CoreGraphics
import Foundation

struct ScreenshotPermissionService {
    var isAuthorized: () -> Bool
    var requestAccess: () -> Bool

    static let live = Self(
        isAuthorized: { CGPreflightScreenCaptureAccess() },
        requestAccess: { CGRequestScreenCaptureAccess() }
    )

    @MainActor
    static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }
}

enum ScreenshotCaptureError: LocalizedError {
    case screenRecordingPermissionRequired

    var errorDescription: String? {
        "Allow Mouth Keyboard in System Settings → Privacy & Security → Screen & System Audio Recording, then try Screenshot again. If macOS asks you to quit and reopen Mouth Keyboard, do that first. Voice dictation does not require this permission."
    }
}

/// Uses the system's interactive, region-only screenshot UI. No custom overlay
/// or simulated keyboard shortcut, and no files written to disk.
@MainActor
protocol NativeScreenshotCapturing: AnyObject {
    func start(onCompletion: @escaping @MainActor () -> Void) throws
    func cancel()
}

@MainActor
final class NativeScreenshotService: NativeScreenshotCapturing {
    private var process: Process?
    private let launch: (Process) throws -> Void
    private let permission: ScreenshotPermissionService

    init(
        permission: ScreenshotPermissionService = .live,
        launch: @escaping (Process) throws -> Void = { try $0.run() }
    ) {
        self.permission = permission
        self.launch = launch
    }

    func start(onCompletion: @escaping @MainActor () -> Void) throws {
        guard process == nil else { return }
        // Permission belongs to Mouth Keyboard even though the selection UI is
        // Apple's. Never launch the capture process after a denial: doing so
        // produces the additional "Screenshots are not allowed" system alert.
        guard permission.isAuthorized() || permission.requestAccess() else {
            throw ScreenshotCaptureError.screenRecordingPermissionRequired
        }
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -s prohibits switching to window mode. -c sends the image to the
        // clipboard. -d lets macOS present capture errors; Escape stays native.
        capture.arguments = ["-i", "-s", "-c", "-x", "-d"]
        capture.standardOutput = FileHandle.nullDevice
        capture.standardError = FileHandle.nullDevice
        capture.terminationHandler = { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.process === finished else { return }
                self.process = nil
                onCompletion()
            }
        }
        process = capture
        do {
            try launch(capture)
        } catch {
            process = nil
            throw error
        }
    }

    func cancel() {
        let capture = process
        process = nil
        if capture?.isRunning == true {
            capture?.terminate()
        }
    }
}
