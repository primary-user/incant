import SwiftUI
import AppKit
import CoreGraphics

/// Pick the dictation key. Four presets for the common cases, or record
/// whatever combination you like.
///
/// Recording listens two ways at once, for the same reason the hotkey itself
/// does. A local NSEvent monitor catches the keystroke and stops it leaking
/// into the window, and a poll reads key state directly so capture still works
/// on a Mac where events are not being delivered to this process.
struct HotkeyRecorder: View {

    @Binding var binding: HotkeyBinding

    @State private var recording = false
    @State private var captured: ModifierMask = []
    @State private var monitor: Any?
    @State private var pollTimer: Timer?
    /// Set once the keyboard is clear, so a key still held from clicking the
    /// button does not get recorded as the shortcut.
    @State private var armed = false
    @State private var ticks = 0

    private static let maxRecordingTicks = 400   // roughly twelve seconds

    init(binding: Binding<HotkeyBinding>) {
        self._binding = binding
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                display

                if recording {
                    Button("Cancel") { stopRecording() }
                        .buttonStyle(GhostButtonStyle())
                } else {
                    Button("Record your own") { startRecording() }
                        .buttonStyle(AccentButtonStyle())
                }

                Spacer(minLength: 0)
            }

            if recording {
                Text(armed
                     ? "Hold the keys you want, then let go. Modifiers on their own, or modifiers plus a key. Escape backs out."
                     : "Let go of everything first.")
                    .font(.incantCallout)
                    .foregroundColor(Theme.accentInk)
            }

            HStack(spacing: Space.xs) {
                ForEach(HotkeyBinding.presets) { preset in
                    presetChip(preset)
                }
                Spacer(minLength: 0)
            }
        }
        .onDisappear { stopRecording() }
    }

    // MARK: - Pieces

    private var display: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: recording ? "record.circle" : "keyboard")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(recording ? Theme.bad : Theme.accentInk)

            Text(displayText)
                .font(.incantKey)
                .foregroundColor(Theme.text)
        }
        .frame(minWidth: 170, minHeight: Theme.controlHeight, alignment: .leading)
        .padding(.horizontal, Space.sm)
        .background(
            RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                .fill(Theme.field)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                .strokeBorder(recording ? Theme.accent.opacity(0.7) : Theme.strokeStrong, lineWidth: 1)
        )
    }

    private var displayText: String {
        guard recording else { return binding.label }
        let symbols = captured.symbols
        return symbols.isEmpty ? "Listening..." : symbols.joined(separator: " ")
    }

    private func presetChip(_ preset: HotkeyBinding.Preset) -> some View {
        PresetChip(preset: preset, selected: binding == preset.binding) {
            stopRecording()
            binding = preset.binding
        }
    }

    // MARK: - Recording

    private func startRecording() {
        guard monitor == nil, pollTimer == nil else { return }

        captured = []
        armed = false
        ticks = 0
        recording = true

        // Swallows the keystroke so it does not reach the window behind.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            capture(modifiers: ModifierMask(modifierFlags: event.modifierFlags),
                    ordinaryKey: event.type == .keyDown ? CGKeyCode(event.keyCode) : nil)
            return nil
        }

        let timer = Timer(timeInterval: 0.03, repeats: true) { _ in
            pollCapture()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        pollTimer?.invalidate()
        pollTimer = nil
        recording = false
        captured = []
        armed = false
        ticks = 0
    }

    private func pollCapture() {
        ticks += 1
        if ticks > HotkeyRecorder.maxRecordingTicks {
            stopRecording()
            return
        }
        capture(modifiers: KeyProbe.modifierMask(), ordinaryKey: KeyProbe.firstOrdinaryKeyDown())
    }

    /// One capture rule, fed by both listeners.
    private func capture(modifiers: ModifierMask, ordinaryKey: CGKeyCode?) {
        guard recording else { return }

        // Wait for a clean keyboard before recording anything, otherwise the
        // key used to press the button gets captured.
        guard armed else {
            if modifiers.isEmpty && ordinaryKey == nil { armed = true }
            return
        }

        if let key = ordinaryKey {
            // Escape on its own backs out without changing anything.
            if key == 53 && modifiers.isEmpty {
                stopRecording()
                return
            }
            binding = HotkeyBinding(modifiers: modifiers, keyCode: Int(key), keyIsModifier: false)
            stopRecording()
            return
        }

        // Modifiers only. Collect everything held, commit when the hands come off.
        if modifiers.isEmpty {
            if !captured.isEmpty {
                binding = HotkeyBinding(modifiers: captured)
                stopRecording()
            }
        } else {
            captured = captured.union(modifiers)
        }
    }
}

/// One suggested key. Its own view so it can answer the pointer.
private struct PresetChip: View {
    let preset: HotkeyBinding.Preset
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.xxs) {
                Text(preset.binding.label)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                Text(preset.name)
                    .font(.incantCaption)
                    .foregroundColor(Theme.textTertiary)
            }
            .foregroundColor(selected || hovering ? Theme.text : Theme.textSecondary)
            .padding(.horizontal, Space.sm)
            .frame(minHeight: Theme.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .fill(selected ? Theme.selection : (hovering ? Theme.fillStrong : Theme.fill))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .strokeBorder(selected ? Theme.accent.opacity(0.55) : Theme.stroke, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
