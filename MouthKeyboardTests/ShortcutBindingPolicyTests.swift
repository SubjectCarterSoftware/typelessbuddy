import AppKit
import KeyboardShortcuts
import XCTest
@testable import MouthKeyboard

@MainActor
final class ShortcutBindingPolicyTests: XCTestCase {
    private static let managedShortcutNames: [KeyboardShortcuts.Name] = [
        .activate, .activateAlt, .activateTertiary,
        .stopSession, .stopSessionAlt, .stopSessionTertiary,
        .cancelSession, .captureScreenshot, .restartSession
    ]

    private var shortcutSnapshot: [KeyboardShortcuts.Name: KeyboardShortcuts.Shortcut?] = [:]

    override func setUp() {
        super.setUp()
        shortcutSnapshot = Dictionary(
            uniqueKeysWithValues: Self.managedShortcutNames.map { name in
                (name, KeyboardShortcuts.getShortcut(for: name))
            }
        )
        KeyboardShortcuts.reset(Self.managedShortcutNames)
    }

    override func tearDown() {
        for (name, shortcut) in shortcutSnapshot {
            KeyboardShortcuts.setShortcut(shortcut, for: name)
        }
        shortcutSnapshot.removeAll()
        super.tearDown()
    }

    func testScreenshotAllowsSingleKeyAndCombinationButRejectsRecordingControls() {
        let preferences = ShellPreferences(userDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        let snapshot = ShortcutBindingSnapshot.current(preferences: preferences)
        for candidate in [KeyboardShortcuts.Shortcut(.s), KeyboardShortcuts.Shortcut(.s, modifiers: [.option])] {
            XCTAssertFalse(ShortcutBindingPolicy.screenshotShortcutConflicts(candidate, snapshot: snapshot))
        }
        XCTAssertTrue(ShortcutBindingPolicy.screenshotShortcutConflicts(
            KeyboardShortcuts.Shortcut(.v, modifiers: [.control]), snapshot: snapshot
        ))
        XCTAssertTrue(ShortcutBindingPolicy.screenshotShortcutConflicts(
            KeyboardShortcuts.Shortcut(.v, modifiers: [.control, .shift]), snapshot: snapshot
        ))
        if let hold = snapshot.primaryHoldShortcut {
            XCTAssertTrue(ShortcutBindingPolicy.screenshotShortcutConflicts(hold, snapshot: snapshot))
        }
    }

    func testRestartRejectsRecordingControlsAndScreenshotKey() {
        let preferences = ShellPreferences(userDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        let screenshotKey = KeyboardShortcuts.Shortcut(.s)
        KeyboardShortcuts.setShortcut(screenshotKey, for: .captureScreenshot)
        let snapshot = ShortcutBindingSnapshot.current(preferences: preferences)

        XCTAssertFalse(ShortcutBindingPolicy.restartShortcutConflicts(
            KeyboardShortcuts.Shortcut(.r, modifiers: [.control]), snapshot: snapshot
        ))
        XCTAssertTrue(ShortcutBindingPolicy.restartShortcutConflicts(screenshotKey, snapshot: snapshot))
        XCTAssertTrue(ShortcutBindingPolicy.restartShortcutConflicts(
            KeyboardShortcuts.Shortcut(.v, modifiers: [.control]), snapshot: snapshot
        ))
        XCTAssertTrue(ShortcutBindingPolicy.restartShortcutConflicts(
            KeyboardShortcuts.Shortcut(.v, modifiers: [.control, .shift]), snapshot: snapshot
        ))
    }

    func testOtherControlsRejectAssignedRestartKey() {
        let preferences = ShellPreferences(userDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        let candidate = KeyboardShortcuts.Shortcut(.r, modifiers: [.control])
        let snapshot = ShortcutBindingSnapshot.current(preferences: preferences)
        XCTAssertTrue(ShortcutBindingPolicy.screenshotShortcutConflicts(candidate, snapshot: snapshot))
        XCTAssertTrue(ShortcutBindingPolicy.tapShortcutConflictsWithHold(candidate, snapshot: snapshot))
        XCTAssertTrue(ShortcutBindingPolicy.holdShortcutConflicts(candidate, slot: .primary, snapshot: snapshot))
    }

    func testRecordingControlsRejectAssignedScreenshotKey() {
        let preferences = ShellPreferences(userDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        let candidate = KeyboardShortcuts.Shortcut(.s)
        KeyboardShortcuts.setShortcut(candidate, for: .captureScreenshot)
        let snapshot = ShortcutBindingSnapshot.current(preferences: preferences)
        XCTAssertTrue(ShortcutBindingPolicy.tapShortcutConflictsWithHold(candidate, snapshot: snapshot))
        XCTAssertTrue(ShortcutBindingPolicy.holdShortcutConflicts(candidate, slot: .primary, snapshot: snapshot))
    }

    func testTapShortcutMayOverlapOtherTapShortcuts() {
        let candidate = KeyboardShortcuts.Shortcut(.v, modifiers: [.control])
        let snapshot = ShortcutBindingSnapshot(
            tapShortcuts: [candidate],
            primaryHoldShortcut: nil,
            secondaryHoldShortcut: nil,
            tertiaryHoldShortcut: nil,
            startMouseButtons: .empty,
            stopMouseButtons: .empty,
            holdMouseButtons: .empty
        )

        XCTAssertFalse(ShortcutBindingPolicy.tapShortcutConflictsWithHold(candidate, snapshot: snapshot))
    }

    func testTapShortcutConflictsWithPrimaryHoldShortcut() {
        let candidate = KeyboardShortcuts.Shortcut(.v, modifiers: [.control])
        let snapshot = ShortcutBindingSnapshot(
            tapShortcuts: [],
            primaryHoldShortcut: candidate,
            secondaryHoldShortcut: nil,
            tertiaryHoldShortcut: nil,
            startMouseButtons: .empty,
            stopMouseButtons: .empty,
            holdMouseButtons: .empty
        )

        XCTAssertTrue(ShortcutBindingPolicy.tapShortcutConflictsWithHold(candidate, snapshot: snapshot))
    }

    func testHoldShortcutConflictsWithTapShortcut() {
        let candidate = KeyboardShortcuts.Shortcut(.v, modifiers: [.control])
        let snapshot = ShortcutBindingSnapshot(
            tapShortcuts: [candidate],
            primaryHoldShortcut: nil,
            secondaryHoldShortcut: nil,
            tertiaryHoldShortcut: nil,
            startMouseButtons: .empty,
            stopMouseButtons: .empty,
            holdMouseButtons: .empty
        )

        XCTAssertTrue(
            ShortcutBindingPolicy.holdShortcutConflicts(
                candidate,
                slot: .primary,
                snapshot: snapshot
            )
        )
    }

    func testHoldShortcutConflictsWithOtherHoldShortcut() {
        let candidate = KeyboardShortcuts.Shortcut(.rightOption, modifiers: [])
        let snapshot = ShortcutBindingSnapshot(
            tapShortcuts: [],
            primaryHoldShortcut: candidate,
            secondaryHoldShortcut: nil,
            tertiaryHoldShortcut: nil,
            startMouseButtons: .empty,
            stopMouseButtons: .empty,
            holdMouseButtons: .empty
        )

        XCTAssertTrue(
            ShortcutBindingPolicy.holdShortcutConflicts(
                candidate,
                slot: .secondary,
                snapshot: snapshot
            )
        )
    }

    func testSanitizedHoldBindingsDropsPrimaryConflictAndKeepsSafeSecondary() {
        let (_, preferences) = makePreferences()
        let tapShortcut = KeyboardShortcuts.Shortcut(.v, modifiers: [.control])
        KeyboardShortcuts.setShortcut(tapShortcut, for: .activate)

        preferences.holdShortcutKeyCode = tapShortcut.carbonKeyCode
        preferences.holdShortcutModifiers = UInt(tapShortcut.modifiers.rawValue)
        preferences.holdShortcutKeyCodeAlt = KeyboardShortcuts.Key.r.rawValue
        preferences.holdShortcutModifiersAlt = UInt(NSEvent.ModifierFlags.option.rawValue)

        let sanitized = ShortcutBindingPolicy.sanitizedHoldBindings(preferences: preferences)

        XCTAssertNil(sanitized.primary)
        XCTAssertEqual(
            sanitized.secondary,
            HoldShortcutBinding(
                keyCode: KeyboardShortcuts.Key.r.rawValue,
                modifiers: UInt(NSEvent.ModifierFlags.option.rawValue)
            )
        )
    }

    func testSanitizedHoldBindingsKeepsPrimaryAndDropsDuplicateSecondary() {
        let (_, preferences) = makePreferences()
        preferences.holdShortcutKeyCode = KeyboardShortcuts.Key.rightOption.rawValue
        preferences.holdShortcutModifiers = 0
        preferences.holdShortcutKeyCodeAlt = KeyboardShortcuts.Key.rightOption.rawValue
        preferences.holdShortcutModifiersAlt = 0

        let sanitized = ShortcutBindingPolicy.sanitizedHoldBindings(preferences: preferences)

        XCTAssertEqual(
            sanitized.primary,
            HoldShortcutBinding(
                keyCode: KeyboardShortcuts.Key.rightOption.rawValue,
                modifiers: 0
            )
        )
        XCTAssertNil(sanitized.secondary)
    }

    func testMouseButtonConflictsOnlyWithHoldBinding() {
        let candidate = MouseButtonBinding(buttonNumber: 4)
        let snapshot = ShortcutBindingSnapshot(
            tapShortcuts: [],
            primaryHoldShortcut: nil,
            secondaryHoldShortcut: nil,
            tertiaryHoldShortcut: nil,
            startMouseButtons: .empty,
            stopMouseButtons: .empty,
            holdMouseButtons: .single(candidate)
        )

        XCTAssertTrue(
            ShortcutBindingPolicy.mouseButtonConflicts(
                candidate,
                action: .startRecording,
                snapshot: snapshot
            )
        )
    }

    func testSanitizedMouseBindingsKeepsSharedStartStopAndDropsConflictingHold() {
        let (_, preferences) = makePreferences()
        preferences.startMouseButtonBindings = .single(MouseButtonBinding(buttonNumber: 4), slot: .primary)
        preferences.stopMouseButtonBindings = .single(MouseButtonBinding(buttonNumber: 4), slot: .secondary)
        preferences.holdMouseButtonBindings = .single(MouseButtonBinding(buttonNumber: 4), slot: .tertiary)

        let sanitized = ShortcutBindingPolicy.sanitizedMouseBindings(preferences: preferences)

        XCTAssertEqual(sanitized.start.binding(for: .primary), MouseButtonBinding(buttonNumber: 4))
        XCTAssertEqual(sanitized.stop.binding(for: .secondary), MouseButtonBinding(buttonNumber: 4))
        XCTAssertTrue(sanitized.hold.isEmpty)
    }

    func testAssigningStartMouseButtonClearsConflictingHoldBinding() {
        let (_, preferences) = makePreferences()
        let binding = MouseButtonBinding(buttonNumber: 4)
        preferences.holdMouseButtonBindings = .single(binding, slot: .primary)

        ShortcutBindingPolicy.assignMouseButtonBinding(
            binding,
            action: .startRecording,
            slot: .secondary,
            preferences: preferences
        )

        XCTAssertEqual(preferences.startMouseButtonBindings.binding(for: .secondary), binding)
        XCTAssertTrue(preferences.holdMouseButtonBindings.isEmpty)
    }

    func testAssigningHoldMouseButtonClearsConflictingTapBindings() {
        let (_, preferences) = makePreferences()
        let binding = MouseButtonBinding(buttonNumber: 4)
        preferences.startMouseButtonBindings = .single(binding, slot: .primary)
        preferences.stopMouseButtonBindings = .single(binding, slot: .secondary)

        ShortcutBindingPolicy.assignMouseButtonBinding(
            binding,
            action: .holdToRecord,
            slot: .tertiary,
            preferences: preferences
        )

        XCTAssertTrue(preferences.startMouseButtonBindings.isEmpty)
        XCTAssertTrue(preferences.stopMouseButtonBindings.isEmpty)
        XCTAssertEqual(preferences.holdMouseButtonBindings.binding(for: .tertiary), binding)
    }

    func testAssigningMouseButtonsKeepsIndependentSlotsForSameAction() {
        let (_, preferences) = makePreferences()
        let primary = MouseButtonBinding(buttonNumber: 4)
        let secondary = MouseButtonBinding(buttonNumber: 5)

        ShortcutBindingPolicy.assignMouseButtonBinding(
            primary,
            action: .startRecording,
            slot: .primary,
            preferences: preferences
        )
        ShortcutBindingPolicy.assignMouseButtonBinding(
            secondary,
            action: .startRecording,
            slot: .secondary,
            preferences: preferences
        )

        XCTAssertEqual(preferences.startMouseButtonBindings.binding(for: .primary), primary)
        XCTAssertEqual(preferences.startMouseButtonBindings.binding(for: .secondary), secondary)
        XCTAssertNil(preferences.startMouseButtonBindings.binding(for: .tertiary))
    }

    private func makePreferences(
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> (UserDefaults, ShellPreferences) {
        let suiteName = "ShortcutBindingPolicyTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create test defaults", file: file, line: line)
            fatalError("Unable to create test defaults")
        }

        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, ShellPreferences(userDefaults: defaults))
    }
}
