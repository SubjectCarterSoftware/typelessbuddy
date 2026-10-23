import AppKit
import Combine
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct ShortcutRecorderField: View {
    let displayText: String
    let isRecording: Bool
    let isNonDefault: Bool
    let isEmpty: Bool
    let accessibilityID: String
    let recordingPrompt: String
    let onClear: () -> Void
    let onStartRecording: () -> Void
    var onReset: (() -> Void)? = nil

    init(
        displayText: String,
        isRecording: Bool,
        isNonDefault: Bool,
        isEmpty: Bool = false,
        accessibilityID: String,
        recordingPrompt: String = "Press key",
        onClear: @escaping () -> Void,
        onStartRecording: @escaping () -> Void,
        onReset: (() -> Void)? = nil
    ) {
        self.displayText = displayText
        self.isRecording = isRecording
        self.isNonDefault = isNonDefault
        self.isEmpty = isEmpty
        self.accessibilityID = accessibilityID
        self.recordingPrompt = recordingPrompt
        self.onClear = onClear
        self.onStartRecording = onStartRecording
        self.onReset = onReset
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(isRecording ? recordingPrompt : displayText)
                .font(.body)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isRecording ? .secondary : (isEmpty ? .secondary : .primary))
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: isEmpty && !isRecording ? .center : .leading
                )
                .padding(.leading, 6)
                .accessibilityIdentifier(accessibilityID)
                .accessibilityLabel(displayText)
                .help(isRecording ? recordingPrompt : displayText)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isRecording else { return }
                    onStartRecording()
                }

            if !isRecording {
                // Reserved affordance slots: fixed size so text never underlaps them.
                if isNonDefault, let onReset {
                    Button(action: onReset) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .frame(width: 12)
                    .help("Reset to default")
                }

                if !isEmpty {
                    Button(action: onClear) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .frame(width: 16)
                    .help("Clear shortcut")
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(
            width: SettingsLayoutMetrics.shortcutRecorderWidth,
            height: SettingsLayoutMetrics.shortcutRecorderHeight
        )
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(SetupColorPalette.raisedControlBackground)
        )
        .contentShape(RoundedRectangle(cornerRadius: 5))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(SetupColorPalette.controlBorder, lineWidth: 0.75)
        )
    }
}

@MainActor
private enum ShortcutRecorderRuntime {
    static func disableManagedShortcuts() {
        HotkeyService.shared.suspendScreenshotShortcut(true)
        HotkeyService.shared.suspendRestartShortcut(true)
        KeyboardShortcuts.disable(.activate, .activateAlt, .activateTertiary)
        KeyboardShortcuts.disable(.stopSession, .stopSessionAlt, .stopSessionTertiary)
        KeyboardShortcuts.disable(.cancelSession)
        HotkeyService.shared.setMouseBindingsEnabled(false)
    }

    static func enableManagedShortcuts() {
        KeyboardShortcuts.enable(.activate, .activateAlt, .activateTertiary)
        KeyboardShortcuts.enable(.stopSession, .stopSessionAlt, .stopSessionTertiary)
        KeyboardShortcuts.enable(.cancelSession)
        HotkeyService.shared.setMouseBindingsEnabled(true)
        HotkeyService.shared.suspendScreenshotShortcut(false)
        HotkeyService.shared.suspendRestartShortcut(false)
    }
}

/// Unlike global start/stop shortcuts, this binding may be a plain letter or
/// function key: it is registered only for an active voice recording.
struct ScreenshotShortcutRecorder: View {
    @ObservedObject var preferences: ShellPreferences
    var onShortcutChanged: () -> Void = {}

    var body: some View {
        RecordingOnlyShortcutRecorder(
            name: .captureScreenshot,
            accessibilityID: "setupWindow.captureScreenshot.recorder",
            preferences: preferences,
            conflicts: ShortcutBindingPolicy.screenshotShortcutConflicts,
            onShortcutChanged: onShortcutChanged
        )
    }
}

/// Default is Ctrl-R; like the screenshot binding it is live only during a recording.
struct RestartShortcutRecorder: View {
    @ObservedObject var preferences: ShellPreferences
    var onShortcutChanged: () -> Void = {}

    var body: some View {
        RecordingOnlyShortcutRecorder(
            name: .restartSession,
            accessibilityID: "setupWindow.restartSession.recorder",
            preferences: preferences,
            conflicts: ShortcutBindingPolicy.restartShortcutConflicts,
            onShortcutChanged: onShortcutChanged
        )
    }
}

private struct RecordingOnlyShortcutRecorder: View {
    let name: KeyboardShortcuts.Name
    let accessibilityID: String
    @ObservedObject var preferences: ShellPreferences
    let conflicts: (KeyboardShortcuts.Shortcut, ShortcutBindingSnapshot) -> Bool
    var onShortcutChanged: () -> Void = {}
    @State private var isRecording = false
    @State private var keyMonitor: Any?
    @State private var cancelMonitor: Any?
    @State private var validationMessage: String?
    @State private var changeNonce = 0

    private var shortcut: KeyboardShortcuts.Shortcut? {
        _ = changeNonce
        return KeyboardShortcuts.getShortcut(for: name)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ShortcutRecorderField(
                displayText: shortcut?.description ?? "Click to set",
                isRecording: isRecording,
                isNonDefault: shortcut != name.defaultShortcut,
                isEmpty: shortcut == nil,
                accessibilityID: accessibilityID,
                recordingPrompt: "Press key or combo",
                onClear: {
                    KeyboardShortcuts.setShortcut(nil, for: name)
                    changed()
                },
                onStartRecording: startRecording
            )
            .help(validationMessage ?? "")
            .overlay(alignment: .bottomLeading) {
                // Floats below the box so a validation message never changes row height.
                if let validationMessage {
                    Text(validationMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .fixedSize()
                        .offset(y: 16)
                }
            }
            .zIndex(1)
        }
        .onDisappear { finishRecording() }
    }

    private func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        validationMessage = nil
        ShortcutRecorderRuntime.disableManagedShortcuts()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                finishRecording()
                return nil
            }
            guard !event.isARepeat, let candidate = KeyboardShortcuts.Shortcut(event: event) else { return nil }
            guard !conflicts(candidate, .current(preferences: preferences)) else {
                validationMessage = "Already used by a recording control. Choose another key."
                return nil
            }
            KeyboardShortcuts.setShortcut(candidate, for: name)
            // setShortcut registers immediately; remove it again until recording
            // resumes. No unmodified key may remain grabbed in Settings.
            HotkeyService.shared.refreshScreenshotShortcut()
            HotkeyService.shared.refreshRestartShortcut()
            changed()
            finishRecording()
            return nil
        }
        cancelMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            finishRecording()
            return event
        }
    }

    private func changed() {
        changeNonce &+= 1
        validationMessage = nil
        onShortcutChanged()
        HotkeyService.shared.refreshScreenshotShortcut()
        HotkeyService.shared.refreshRestartShortcut()
    }

    private func finishRecording() {
        guard isRecording else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let cancelMonitor { NSEvent.removeMonitor(cancelMonitor) }
        keyMonitor = nil
        cancelMonitor = nil
        isRecording = false
        ShortcutRecorderRuntime.enableManagedShortcuts()
    }
}

struct TapShortcutSlotRecorder: View {
    let slot: ShortcutBindingSlot
    let name: KeyboardShortcuts.Name
    @ObservedObject var preferences: ShellPreferences
    let mouseAction: MouseButtonShortcutAction
    let mouseBindings: MouseButtonBindingSet
    let accessibilityID: String
    var onShortcutChanged: () -> Void = {}

    @State private var isRecording = false
    @State private var keyMonitor: Any?
    @State private var mouseMonitor: Any?
    @State private var cancelMonitor: Any?
    @State private var shortcutBeforeRecording: KeyboardShortcuts.Shortcut?
    @State private var mouseBindingsBeforeRecording: MouseButtonBindingSet = .empty
    @State private var lastCancelTime: Date = .distantPast

    private let emptyShortcutText = "Click to set"

    private var currentShortcut: KeyboardShortcuts.Shortcut? {
        KeyboardShortcuts.getShortcut(for: name)
    }

    private var mouseBinding: MouseButtonBinding? {
        mouseBindings.binding(for: slot)
    }

    private var isMouseAssignedToSlot: Bool {
        mouseBinding != nil
    }

    private var displayText: String {
        if isMouseAssignedToSlot, let mouseBinding {
            return mouseBinding.displayName
        }
        return currentShortcut?.description ?? emptyShortcutText
    }

    private var isEmpty: Bool {
        !isMouseAssignedToSlot && currentShortcut == nil
    }

    private var isNonDefault: Bool {
        if isMouseAssignedToSlot {
            return true
        }
        return currentShortcut != name.defaultShortcut
    }

    var body: some View {
        ShortcutRecorderField(
            displayText: displayText,
            isRecording: isRecording,
            isNonDefault: isNonDefault,
            isEmpty: isEmpty,
            accessibilityID: accessibilityID,
            recordingPrompt: "Press key/button",
            onClear: clearCurrentBinding,
            onStartRecording: {
                guard Date().timeIntervalSince(lastCancelTime) > 0.3 else { return }
                startRecording()
            },
            onReset: resetToDefault
        )
        .onDisappear { cancelRecording() }
    }

    private func startRecording() {
        shortcutBeforeRecording = currentShortcut
        mouseBindingsBeforeRecording = mouseBindings
        isRecording = true
        ShortcutRecorderRuntime.disableManagedShortcuts()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            if event.keyCode == 53 {
                cancelRecording()
                return nil
            }

            let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .shift, .control]
            let modifiers = event.modifierFlags.intersection(relevantModifiers)
            let isFunctionKey = (0x60...0x6F).contains(Int(event.keyCode))
                || (0x40...0x4F).contains(Int(event.keyCode))

            guard !modifiers.subtracting(.shift).isEmpty || isFunctionKey else {
                NSSound.beep()
                return nil
            }

            guard let shortcut = KeyboardShortcuts.Shortcut(event: event) else {
                NSSound.beep()
                return nil
            }

            let snapshot = ShortcutBindingSnapshot.current(preferences: preferences)
            guard !ShortcutBindingPolicy.tapShortcutConflictsWithHold(shortcut, snapshot: snapshot) else {
                NSSound.beep()
                return nil
            }

            KeyboardShortcuts.setShortcut(shortcut, for: name)
            clearMouseBindingIfAssignedToSlot()
            onShortcutChanged()
            finishRecording()
            return nil
        }

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown]) { event in
            let candidate = MouseButtonBinding(buttonNumber: Int(event.buttonNumber))
            KeyboardShortcuts.setShortcut(nil, for: name)
            ShortcutBindingPolicy.assignMouseButtonBinding(
                candidate,
                action: mouseAction,
                slot: slot,
                preferences: preferences
            )
            HotkeyService.shared.configureMouseBindings()
            onShortcutChanged()
            finishRecording()
            return nil
        }

        cancelMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            cancelRecording()
            return event
        }
    }

    private func clearCurrentBinding() {
        if isMouseAssignedToSlot {
            setMouseBinding(nil, slot: slot)
            HotkeyService.shared.configureMouseBindings()
        } else {
            KeyboardShortcuts.setShortcut(nil, for: name)
        }
        onShortcutChanged()
    }

    private func resetToDefault() {
        KeyboardShortcuts.reset(name)
        if isMouseAssignedToSlot {
            setMouseBinding(nil, slot: slot)
            HotkeyService.shared.configureMouseBindings()
        }
        onShortcutChanged()
    }

    private func clearMouseBindingIfAssignedToSlot() {
        guard isMouseAssignedToSlot else { return }
        setMouseBinding(nil, slot: slot)
        HotkeyService.shared.configureMouseBindings()
    }

    private func cancelRecording() {
        guard isRecording else { return }
        KeyboardShortcuts.setShortcut(shortcutBeforeRecording, for: name)
        setMouseBindings(mouseBindingsBeforeRecording)
        HotkeyService.shared.configureMouseBindings()
        lastCancelTime = Date()
        finishRecording()
    }

    private func finishRecording() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
        }
        if let cancelMonitor {
            NSEvent.removeMonitor(cancelMonitor)
        }
        keyMonitor = nil
        mouseMonitor = nil
        cancelMonitor = nil
        shortcutBeforeRecording = nil
        mouseBindingsBeforeRecording = .empty
        isRecording = false
        ShortcutRecorderRuntime.enableManagedShortcuts()
    }

    private func setMouseBinding(_ binding: MouseButtonBinding?, slot: ShortcutBindingSlot) {
        var bindings = mouseBindingsForAction()
        bindings.set(binding, for: slot)
        setMouseBindings(bindings)
    }

    private func setMouseBindings(_ bindings: MouseButtonBindingSet) {
        switch mouseAction {
        case .startRecording:
            preferences.startMouseButtonBindings = bindings
        case .stopRecording:
            preferences.stopMouseButtonBindings = bindings
        case .holdToRecord:
            preferences.holdMouseButtonBindings = bindings
        }
    }

    private func mouseBindingsForAction() -> MouseButtonBindingSet {
        switch mouseAction {
        case .startRecording:
            return preferences.startMouseButtonBindings
        case .stopRecording:
            return preferences.stopMouseButtonBindings
        case .holdToRecord:
            return preferences.holdMouseButtonBindings
        }
    }
}

private enum HoldShortcutDisplayName {
    static func format(keyCode: Int, modifiers: UInt) -> String {
        let nsFlags = NSEvent.ModifierFlags(rawValue: modifiers)
        var symbols = ""
        if nsFlags.contains(.control) { symbols += "⌃" }
        if nsFlags.contains(.option) { symbols += "⌥" }
        if nsFlags.contains(.shift) { symbols += "⇧" }
        if nsFlags.contains(.command) { symbols += "⌘" }

        if let modName = HoldModifierKey.displayName(for: keyCode) {
            return symbols.isEmpty ? modName : symbols + " " + modName
        }

        let key = KeyboardShortcuts.Key(rawValue: keyCode)
        let shortcut = KeyboardShortcuts.Shortcut(key)
        let keyChar = shortcut.description.trimmingCharacters(in: .whitespaces)
        return symbols.isEmpty ? keyChar : symbols + keyChar
    }
}

struct HoldShortcutSlotRecorder: View {
    let slot: HoldShortcutSlot
    @ObservedObject var preferences: ShellPreferences
    let keyCode: Int
    let modifiers: UInt
    let defaultKeyCode: Int
    let defaultModifiers: UInt
    let mouseBindings: MouseButtonBindingSet
    let accessibilityID: String
    let onRecordKey: (Int, UInt) -> Void
    let onClearKey: () -> Void
    let onResetKey: () -> Void

    @State private var isRecording = false
    @State private var keyMonitor: Any?
    @State private var mouseMonitor: Any?
    @State private var cancelMonitor: Any?
    @State private var pendingModifierKeyCode: Int?
    @State private var keyCodeBeforeRecording: Int?
    @State private var modifiersBeforeRecording: UInt?
    @State private var mouseBindingsBeforeRecording: MouseButtonBindingSet = .empty
    @State private var lastCancelTime: Date = .distantPast

    private let emptyShortcutText = "Click to set"

    private var mouseBinding: MouseButtonBinding? {
        mouseBindings.binding(for: slot)
    }

    private var isMouseAssignedToSlot: Bool {
        mouseBinding != nil
    }

    private var displayText: String {
        if isMouseAssignedToSlot, let mouseBinding {
            return mouseBinding.displayName
        }
        guard keyCode >= 0 else { return emptyShortcutText }
        return HoldShortcutDisplayName.format(keyCode: keyCode, modifiers: modifiers)
    }

    private var isEmpty: Bool {
        !isMouseAssignedToSlot && keyCode < 0
    }

    private var isNonDefault: Bool {
        if isMouseAssignedToSlot {
            return true
        }
        return keyCode != defaultKeyCode || modifiers != defaultModifiers
    }

    var body: some View {
        ShortcutRecorderField(
            displayText: displayText,
            isRecording: isRecording,
            isNonDefault: isNonDefault,
            isEmpty: isEmpty,
            accessibilityID: accessibilityID,
            recordingPrompt: "Press key/button",
            onClear: clearCurrentBinding,
            onStartRecording: {
                guard Date().timeIntervalSince(lastCancelTime) > 0.3 else { return }
                startRecording()
            },
            onReset: resetToDefault
        )
        .onDisappear { cancelRecording() }
    }

    private func startRecording() {
        keyCodeBeforeRecording = keyCode
        modifiersBeforeRecording = modifiers
        mouseBindingsBeforeRecording = mouseBindings
        isRecording = true
        pendingModifierKeyCode = nil
        ShortcutRecorderRuntime.disableManagedShortcuts()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    cancelRecording()
                    return nil
                }
                pendingModifierKeyCode = nil
                let relevantModifiers = HoldModifierKey.relevantNSEventFlags
                let kc = Int(event.keyCode)
                let mods = event.modifierFlags.intersection(relevantModifiers).rawValue
                if !conflictsWithOtherBindings(keyCode: kc, modifiers: mods) {
                    recordKey(keyCode: kc, modifiers: mods)
                } else {
                    NSSound.beep()
                }
                return nil
            }

            if event.type == .flagsChanged {
                let kc = Int(event.keyCode)
                if HoldModifierKey.contains(kc) {
                    let flag = HoldModifierKey.nsEventFlag(for: kc)
                    if event.modifierFlags.contains(flag) {
                        pendingModifierKeyCode = kc
                    } else if pendingModifierKeyCode == kc {
                        let relevantModifiers = HoldModifierKey.relevantNSEventFlags
                        let remaining = event.modifierFlags.intersection(relevantModifiers)
                        if remaining.isEmpty {
                            recordKey(keyCode: kc, modifiers: 0)
                        }
                        pendingModifierKeyCode = nil
                    }
                }
            }
            return event
        }

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown]) { event in
            let candidate = MouseButtonBinding(buttonNumber: Int(event.buttonNumber))
            onRecordKey(-1, 0)
            ShortcutBindingPolicy.assignMouseButtonBinding(
                candidate,
                action: .holdToRecord,
                slot: slot,
                preferences: preferences
            )
            HotkeyService.shared.configureMouseBindings()
            finishRecording()
            return nil
        }

        cancelMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            cancelRecording()
            return event
        }
    }

    private func conflictsWithOtherBindings(keyCode: Int, modifiers: UInt) -> Bool {
        let key = KeyboardShortcuts.Key(rawValue: keyCode)
        let candidate = KeyboardShortcuts.Shortcut(
            key,
            modifiers: NSEvent.ModifierFlags(rawValue: modifiers)
        )
        let snapshot = ShortcutBindingSnapshot.current(preferences: preferences)
        return ShortcutBindingPolicy.holdShortcutConflicts(candidate, slot: slot, snapshot: snapshot)
    }

    private func recordKey(keyCode: Int, modifiers: UInt) {
        onRecordKey(keyCode, modifiers)
        clearMouseBindingIfAssignedToSlot()
        finishRecording()
    }

    private func clearCurrentBinding() {
        if isMouseAssignedToSlot {
            setMouseBinding(nil, slot: slot)
            HotkeyService.shared.configureMouseBindings()
        } else {
            onClearKey()
        }
    }

    private func resetToDefault() {
        onResetKey()
        if isMouseAssignedToSlot {
            setMouseBinding(nil, slot: slot)
            HotkeyService.shared.configureMouseBindings()
        }
    }

    private func clearMouseBindingIfAssignedToSlot() {
        guard isMouseAssignedToSlot else { return }
        setMouseBinding(nil, slot: slot)
        HotkeyService.shared.configureMouseBindings()
    }

    private func cancelRecording() {
        guard isRecording else { return }
        if let keyCodeBeforeRecording, let modifiersBeforeRecording {
            onRecordKey(keyCodeBeforeRecording, modifiersBeforeRecording)
        }
        preferences.holdMouseButtonBindings = mouseBindingsBeforeRecording
        HotkeyService.shared.configureMouseBindings()
        lastCancelTime = Date()
        finishRecording()
    }

    private func finishRecording() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
        }
        if let cancelMonitor {
            NSEvent.removeMonitor(cancelMonitor)
        }
        keyMonitor = nil
        mouseMonitor = nil
        cancelMonitor = nil
        pendingModifierKeyCode = nil
        keyCodeBeforeRecording = nil
        modifiersBeforeRecording = nil
        mouseBindingsBeforeRecording = .empty
        isRecording = false
        ShortcutRecorderRuntime.enableManagedShortcuts()
    }

    private func setMouseBinding(_ binding: MouseButtonBinding?, slot: ShortcutBindingSlot) {
        var bindings = preferences.holdMouseButtonBindings
        bindings.set(binding, for: slot)
        preferences.holdMouseButtonBindings = bindings
    }
}
