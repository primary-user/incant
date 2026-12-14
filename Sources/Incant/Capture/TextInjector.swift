import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Drops text at the insertion point of whatever app has focus.
///
/// Every reliable approach on macOS is some flavour of "put it on the clipboard
/// and press Command-V", because that is the one path every app supports. The
/// previous clipboard contents are captured first and put back afterwards, so
/// dictating does not eat whatever you had copied.
enum TextInjector {

    private typealias Snapshot = [[NSPasteboard.PasteboardType: Data]]

    /// The V key on a QWERTY keyboard, and the fallback everywhere else.
    private static let qwertyV: CGKeyCode = 9

    /// How long the dictation stays on the clipboard before the old contents
    /// go back. Slow readers, a remote desktop or a virtual machine among
    /// them, ask for the clipboard well after the keystroke, and at 0.28
    /// seconds they could be handed the old clipboard instead of your words.
    private static let restoreDelayMicroseconds: UInt32 = 600_000

    /// The nspasteboard.org marker for a clipboard entry that is only passing
    /// through. Clipboard history apps that honour it skip the entry, so they
    /// do not fill up with a copy of every dictation.
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    static func paste(_ text: String, completion: (() -> Void)? = nil) {
        guard !text.isEmpty else {
            completion?()
            return
        }

        let pasteboard = NSPasteboard.general
        let saved = snapshot(of: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: transientType)
        let ours = pasteboard.changeCount
        // Asked here, on the main thread, where the keyboard layout calls
        // are allowed.
        let pasteKey = pasteKeyCode()

        DispatchQueue.global(qos: .userInitiated).async {
            // Let the frontmost app notice the new clipboard contents.
            usleep(12_000)
            pressCommand(pasteKey)

            // As far as the user is concerned the dictation is finished here.
            DispatchQueue.main.async { completion?() }

            // Putting the old clipboard back is housekeeping. Give the paste
            // time to land first, but do not make anyone wait on it.
            usleep(restoreDelayMicroseconds)
            DispatchQueue.main.async {
                // Only put the old clipboard back if nothing has touched it
                // since. Something you copied in that moment wins.
                guard pasteboard.changeCount == ours else {
                    DebugLog.write("clipboard changed during paste, not restoring it")
                    return
                }
                restore(saved, to: pasteboard)
            }
        }
    }

    /// For when the paste keystroke cannot be sent. The text stays on the
    /// clipboard, and nothing is restored over it.
    static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - Keystroke

    /// The key that means Paste under the keyboard layout in use.
    ///
    /// A synthetic keystroke names a physical key, not a letter. Key 9 is V
    /// on QWERTY, but on Dvorak that same key types K, so Command with key 9
    /// was Command K and nothing was pasted. This asks the layout which key
    /// gives "v" while Command is held. That also gets "Dvorak, QWERTY
    /// Command" and the non Latin layouts right, since they answer with their
    /// Latin letters when Command is down. Main thread only.
    private static func pasteKeyCode() -> CGKeyCode {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return qwertyV }

        let layoutData = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        let keyboardType = UInt32(LMGetKbdType())
        let commandHeld = UInt32((cmdKey >> 8) & 0xFF)

        return layoutData.withUnsafeBytes { bytes -> CGKeyCode in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return qwertyV
            }

            func letter(for code: UInt16) -> String? {
                var deadKeys: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout,
                    code,
                    UInt16(kUCKeyActionDown),
                    commandHeld,
                    keyboardType,
                    OptionBits(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeys,
                    4,
                    &length,
                    &characters
                )
                guard status == 0, length > 0 else { return nil }
                return String(utf16CodeUnits: characters, count: length).lowercased()
            }

            // The usual case, checked first so most layouts cost one lookup.
            if letter(for: qwertyV) == "v" { return qwertyV }

            var code: UInt16 = 0
            while code < 128 {
                if letter(for: code) == "v" {
                    DebugLog.write("paste: this layout has V on key \(code)")
                    return code
                }
                code += 1
            }
            return qwertyV
        }
    }

    private static func pressCommand(_ key: CGKeyCode) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        source.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalKeyboardEvents],
            state: .eventSuppressionStateSuppressionInterval
        )

        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        else { return }

        // Set the flags outright so any modifier the user is still holding does
        // not turn this into a different shortcut.
        down.flags = .maskCommand
        up.flags = .maskCommand

        down.post(tap: .cghidEventTap)
        usleep(8_000)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - Clipboard preservation

    private static func snapshot(of pasteboard: NSPasteboard) -> Snapshot {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { item in
            var stored: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { stored[type] = data }
            }
            return stored
        }
    }

    private static func restore(_ snapshot: Snapshot, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }

        let items: [NSPasteboardItem] = snapshot.compactMap { stored in
            guard !stored.isEmpty else { return nil }
            let item = NSPasteboardItem()
            for (type, data) in stored { item.setData(data, forType: type) }
            return item
        }
        guard !items.isEmpty else { return }
        _ = pasteboard.writeObjects(items)
    }

    /// Name of the app that will receive the paste, for the history log.
    static var frontmostAppName: String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
    }
}
