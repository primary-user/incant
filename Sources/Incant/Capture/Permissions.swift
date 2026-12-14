import AppKit
import AVFoundation
import ApplicationServices

enum PermissionState {
    case granted
    case denied
    case notDetermined
}

/// The two permissions Incant genuinely needs: the microphone to hear you,
/// and Accessibility so it is allowed to watch for the hold key and press
/// Command-V in another app.
enum Permissions {

    // MARK: - Microphone

    static var microphone: PermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    @discardableResult
    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    // MARK: - Accessibility

    static var accessibility: PermissionState {
        AXIsProcessTrusted() ? .granted : .denied
    }

    /// Shows the system "open Privacy & Security" alert. macOS only shows it
    /// once per app version, so the UI never relies on it alone.
    static func promptForAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // MARK: - Deep links into System Settings

    /// Wipes this app's Accessibility entry so macOS can grant it again.
    ///
    /// An ad-hoc signed app gets a new identity on every build, which is the
    /// usual reason the switch looks on but the hotkey is dead. Clearing the
    /// stale entry is the fix, and it beats explaining the minus button.
    @discardableResult
    static func resetAccessibilityPermission() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = ["reset", "Accessibility", bundleID]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice

        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            return false
        }
    }

    static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openKeyboardSettings() {
        open("x-apple.systempreferences:com.apple.preference.keyboard")
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
