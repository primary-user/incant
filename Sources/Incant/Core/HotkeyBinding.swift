import AppKit
import CoreGraphics

/// The five modifiers Incant cares about, in one comparable value.
struct ModifierMask: OptionSet, Codable, Hashable {
    let rawValue: Int

    init(rawValue: Int) { self.rawValue = rawValue }

    static let control = ModifierMask(rawValue: 1 << 0)
    static let option = ModifierMask(rawValue: 1 << 1)
    static let shift = ModifierMask(rawValue: 1 << 2)
    static let command = ModifierMask(rawValue: 1 << 3)
    static let fn = ModifierMask(rawValue: 1 << 4)

    init(eventFlags flags: CGEventFlags) {
        var mask: ModifierMask = []
        if flags.contains(.maskControl) { mask.insert(.control) }
        if flags.contains(.maskAlternate) { mask.insert(.option) }
        if flags.contains(.maskShift) { mask.insert(.shift) }
        if flags.contains(.maskCommand) { mask.insert(.command) }
        if flags.contains(.maskSecondaryFn) { mask.insert(.fn) }
        self = mask
    }

    init(modifierFlags flags: NSEvent.ModifierFlags) {
        var mask: ModifierMask = []
        if flags.contains(.control) { mask.insert(.control) }
        if flags.contains(.option) { mask.insert(.option) }
        if flags.contains(.shift) { mask.insert(.shift) }
        if flags.contains(.command) { mask.insert(.command) }
        if flags.contains(.function) { mask.insert(.fn) }
        self = mask
    }

    /// Written the way macOS writes them, in the usual order.
    var symbols: [String] {
        var out: [String] = []
        if contains(.fn) { out.append("fn") }
        if contains(.control) { out.append("\u{2303}") }
        if contains(.option) { out.append("\u{2325}") }
        if contains(.shift) { out.append("\u{21E7}") }
        if contains(.command) { out.append("\u{2318}") }
        return out
    }
}

/// What you hold down to talk.
///
/// Two shapes. Either a set of modifiers held together and nothing else, which
/// is what Control plus Option is, or a set of modifiers plus one ordinary key.
/// `keyIsModifier` covers the side specific cases, where the key code names a
/// physical modifier such as the right Option key rather than a letter.
struct HotkeyBinding: Codable, Equatable, Hashable {
    var modifiers: ModifierMask
    var keyCode: Int?
    var keyIsModifier: Bool

    init(modifiers: ModifierMask, keyCode: Int? = nil, keyIsModifier: Bool = false) {
        self.modifiers = modifiers
        self.keyCode = keyCode
        self.keyIsModifier = keyIsModifier
    }

    /// True when nothing but modifiers has to be held, so the event tap can
    /// stay passive and never swallow a keystroke.
    var isModifierOnly: Bool { keyCode == nil || keyIsModifier }

    var isValid: Bool { !modifiers.isEmpty || keyCode != nil }

    // MARK: - Presets

    static let controlOption = HotkeyBinding(modifiers: [.control, .option])
    static let globe = HotkeyBinding(modifiers: [.fn])
    static let rightOption = HotkeyBinding(modifiers: [.option], keyCode: 61, keyIsModifier: true)
    static let rightCommand = HotkeyBinding(modifiers: [.command], keyCode: 54, keyIsModifier: true)

    struct Preset: Identifiable, Hashable {
        let id: String
        let binding: HotkeyBinding
        var name: String { id }
    }

    static let presets: [Preset] = [
        Preset(id: "Control Option", binding: .controlOption),
        Preset(id: "Globe", binding: .globe),
        Preset(id: "Right Option", binding: .rightOption),
        Preset(id: "Right Command", binding: .rightCommand)
    ]

    // MARK: - Display

    /// What goes on the key cap, for example "⌃ ⌥" or "Right ⌥" or "⌃ ⌥ Space".
    var label: String {
        if keyIsModifier, let keyCode, let name = HotkeyBinding.modifierKeyName(keyCode) {
            return name
        }

        var parts = modifiers.symbols
        if let keyCode, !keyIsModifier {
            parts.append(HotkeyBinding.keyName(for: keyCode))
        }
        return parts.isEmpty ? "Not set" : parts.joined(separator: " ")
    }

    /// A line of guidance under the picker, when there is something worth saying.
    var advice: String? {
        if modifiers.contains(.fn) {
            return "Careful with this one on an external keyboard. Many of them, Keychron included, handle Fn inside the keyboard to switch layers, so it never reaches macOS and nothing on the Mac can see it. And if pressing globe opens the emoji picker, set System Settings > Keyboard > \"Press globe key to\" to \"Do Nothing\"."
        }
        if keyIsModifier {
            return "Only the right hand key triggers this, so the left one keeps working the way it always has."
        }
        if isModifierOnly {
            return "Hold them together. Neither key on its own does anything, so your normal shortcuts still work."
        }
        if modifiers.isEmpty {
            return "This is a bare key with no modifiers, so it will start dictating every single time you press it. Fine for something like F13 that you never otherwise touch, painful for anything you type."
        }
        return "Incant swallows this key while the modifiers are held, so it will not type into whatever app you are in."
    }

    // MARK: - Key code names

    static func isModifierKeyCode(_ code: Int) -> Bool {
        modifierKeyName(code) != nil || code == 57
    }

    static func modifierKeyName(_ code: Int) -> String? {
        switch code {
        case 54: return "Right \u{2318}"
        case 55: return "Left \u{2318}"
        case 56: return "Left \u{21E7}"
        case 58: return "Left \u{2325}"
        case 59: return "Left \u{2303}"
        case 60: return "Right \u{21E7}"
        case 61: return "Right \u{2325}"
        case 62: return "Right \u{2303}"
        case 63: return "fn"
        default: return nil
        }
    }

    static func keyName(for code: Int) -> String {
        if let name = keyNames[code] { return name }
        return "Key \(code)"
    }

    private static let keyNames: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
        34: "I", 35: "P", 36: "Return", 37: "L", 38: "J", 39: "'", 40: "K",
        41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
        48: "Tab", 49: "Space", 50: "`", 51: "Delete", 53: "Esc",
        65: "Pad .", 67: "Pad *", 69: "Pad +", 71: "Clear", 75: "Pad /", 76: "Enter",
        78: "Pad -", 81: "Pad =", 82: "Pad 0", 83: "Pad 1", 84: "Pad 2", 85: "Pad 3",
        86: "Pad 4", 87: "Pad 5", 88: "Pad 6", 89: "Pad 7", 91: "Pad 8", 92: "Pad 9",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
        105: "F13", 107: "F14", 109: "F10", 111: "F12", 113: "F15",
        114: "Help", 115: "Home", 116: "Page Up", 117: "Fwd Delete", 118: "F4",
        119: "End", 120: "F2", 121: "Page Down", 122: "F1",
        123: "\u{2190}", 124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}"
    ]
}
