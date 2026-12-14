import CoreGraphics

/// Pull based reads of the keyboard.
///
/// Nothing here waits to be handed an event. Every call asks the window server
/// what is true right now, which is what keeps the hotkey alive on a machine
/// where event delivery to this process is blocked. None of it needs
/// Accessibility permission.
enum KeyProbe {

    /// Key codes of the physical modifier keys, left and right.
    static let modifierKeyCodes: Set<CGKeyCode> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    /// Highest key code worth scanning. Covers the whole standard layout
    /// including the function row and the numeric keypad.
    static let maxKeyCode: CGKeyCode = 127

    static func isDown(_ key: CGKeyCode) -> Bool {
        CGEventSource.keyState(.combinedSessionState, key: key)
    }

    static var rawFlags: CGEventFlags {
        CGEventSource.flagsState(.combinedSessionState)
    }

    /// Modifiers held right now.
    ///
    /// The flag word alone misses the fn key on plenty of keyboards, so the per
    /// key reading is unioned in on top of it.
    static func modifierMask() -> ModifierMask {
        var mask = ModifierMask(eventFlags: rawFlags)
        if isDown(59) || isDown(62) { mask.insert(.control) }
        if isDown(58) || isDown(61) { mask.insert(.option) }
        if isDown(56) || isDown(60) { mask.insert(.shift) }
        if isDown(55) || isDown(54) { mask.insert(.command) }
        if isDown(63) { mask.insert(.fn) }
        return mask
    }

    /// The first ordinary key currently held, modifiers ignored. Used by the
    /// shortcut recorder so it can capture a key without being handed an event.
    static func firstOrdinaryKeyDown() -> CGKeyCode? {
        var code: CGKeyCode = 0
        while code <= maxKeyCode {
            if !modifierKeyCodes.contains(code), isDown(code) { return code }
            code += 1
        }
        return nil
    }
}
