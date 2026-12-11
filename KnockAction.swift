import AppKit
import Foundation

/// What KnockOpen does for a group of knocks.
enum KnockAction: Codable, Equatable {
    case app(path: String)
    case keys(KeyCombo)
    case shortcut(AppleShortcut)

    var isKeys: Bool {
        if case .keys = self { return true }
        return false
    }
}

/// A key plus the modifiers held with it, such as ⌘⇧4.
struct KeyCombo: Codable, Equatable, Sendable {
    /// The key's position on the keyboard, as macOS numbers them.
    let keyCode: UInt16
    /// The raw value of the NSEvent.ModifierFlags in `allowedModifiers`.
    let modifiers: UInt
    /// The key's name, worked out once so it doesn't change with the keyboard layout.
    let keyName: String

    static let allowedModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command, .function]

    init(keyCode: UInt16, flags: NSEvent.ModifierFlags, keyName: String) {
        var kept = flags.intersection(KeyCombo.allowedModifiers)
        if KeyCombo.impliesFunctionFlag.contains(keyCode) {
            // macOS adds this flag to arrows and F keys itself, whether or not fn is held.
            kept.remove(.function)
        }
        self.keyCode = keyCode
        self.modifiers = kept.rawValue
        self.keyName = KeyCombo.specialKeys[keyCode] ?? keyName
    }

    init(event: NSEvent) {
        let typed = event.characters(byApplyingModifiers: []) ?? ""
        let name = typed.isEmpty ? "Key \(event.keyCode)" : typed.uppercased()
        self.init(keyCode: event.keyCode, flags: event.modifierFlags, keyName: name)
    }

    var flags: NSEvent.ModifierFlags {
        return NSEvent.ModifierFlags(rawValue: modifiers)
    }

    /// For example "⌃⌥⇧⌘A", in the order macOS menus use.
    var text: String {
        var result = ""
        if flags.contains(.function) { result += "fn " }
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result + keyName
    }

    private static let specialKeys: [UInt16: String] = [
        36: "Return", 76: "Enter", 48: "Tab", 49: "Space", 51: "Delete", 117: "Forward Delete", 53: "Esc",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    private static let impliesFunctionFlag: Set<UInt16> = [
        117, 123, 124, 125, 126, 115, 119, 116, 121,
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]
}

/// System shortcuts that macOS can grab before KnockOpen gets to record them.
struct KeyPreset: Identifiable {
    let title: String
    let combo: KeyCombo

    var id: String { return title }

    static let all = [
        KeyPreset(title: "Screenshot of an Area", combo: KeyCombo(keyCode: 21, flags: [.command, .shift], keyName: "4")),
        KeyPreset(title: "Screenshot Tools", combo: KeyCombo(keyCode: 23, flags: [.command, .shift], keyName: "5")),
        KeyPreset(title: "Spotlight", combo: KeyCombo(keyCode: 49, flags: [.command], keyName: "Space")),
        KeyPreset(title: "Mission Control", combo: KeyCombo(keyCode: 126, flags: [.control], keyName: "↑")),
    ]
}
