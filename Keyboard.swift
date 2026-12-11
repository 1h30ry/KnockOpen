import AppKit
import ApplicationServices
import Carbon
import Foundation

/// Presses keys on the user's behalf. macOS only allows it with the Accessibility permission.
enum KeyPresser {
    static var isAllowed: Bool {
        return AXIsProcessTrusted()
    }

    /// Adds KnockOpen to the Accessibility list, where the user can switch it on.
    static func askForPermission() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func press(_ combo: KeyCombo) {
        for event in events(for: combo) {
            event.post(tap: .cghidEventTap)
        }
    }

    /// Modifiers go down, the key is tapped, then the modifiers come back up in reverse.
    static func events(for combo: KeyCombo) -> [CGEvent] {
        let source = CGEventSource(stateID: .privateState)
        var events: [CGEvent] = []
        var held: CGEventFlags = []

        func add(_ keyCode: UInt16, down: Bool, isModifier: Bool) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
            // Arrows and F keys start with flags of their own, which system shortcuts look for.
            event.flags = isModifier ? held : event.flags.union(held)
            events.append(event)
        }

        let wanted = modifierKeys.filter { combo.flags.contains($0.flag) }
        for modifier in wanted {
            held.insert(modifier.cgFlag)
            add(modifier.keyCode, down: true, isModifier: true)
        }
        add(combo.keyCode, down: true, isModifier: false)
        add(combo.keyCode, down: false, isModifier: false)
        for modifier in wanted.reversed() {
            held.remove(modifier.cgFlag)
            add(modifier.keyCode, down: false, isModifier: true)
        }
        return events
    }

    private static let modifierKeys: [(flag: NSEvent.ModifierFlags, cgFlag: CGEventFlags, keyCode: UInt16)] = [
        (.control, .maskControl, 59),
        (.option, .maskAlternate, 58),
        (.shift, .maskShift, 56),
        (.command, .maskCommand, 55),
        (.function, .maskSecondaryFn, 63),
    ]
}

/// Waits for the user to press the keys they want.
@MainActor
final class KeyRecorder {
    private var monitor: Any?
    private var hotKeyToken: UnsafeMutableRawPointer?

    /// Calls `done` once, with nil if the user pressed Esc.
    func start(_ done: @escaping @MainActor (KeyCombo?) -> Void) {
        stop()
        // Lets shortcuts macOS uses itself, such as ⌘Space, be recorded.
        // Does nothing until the Accessibility permission is given.
        hotKeyToken = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self = self, self.monitor != nil, !event.isARepeat else { return }
                self.stop()
                let combo = KeyCombo(event: event)
                let isPlainEscape = combo.keyCode == 53 && combo.modifiers == 0
                done(isPlainEscape ? nil : combo)
            }
            return nil
        }
    }

    func stop() {
        if let monitor = monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if let token = hotKeyToken {
            PopSymbolicHotKeyMode(token)
        }
        hotKeyToken = nil
    }
}
