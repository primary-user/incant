import SwiftUI
import AppKit
import Combine

struct HomeView: View {

    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var controller = DictationController.shared
    @ObservedObject private var history = HistoryStore.shared

    @State private var micState: PermissionState = Permissions.microphone
    @State private var accessibilityState: PermissionState = Permissions.accessibility
    @State private var showDiagnostics = false

    private let ticker = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                hero

                // Only shown when there is something to do. A card announcing
                // that everything is fine was noise on every visit.
                if micState != .granted || accessibilityState != .granted {
                    permissionsSection
                } else if !controller.hotkeyIsActive {
                    keyProblemRow
                }

                statsRow
                recentCard
                refineCard
                diagnosticsSection
            }
            .pageColumn()
            .padding(.bottom, Space.lg)
        }
        .onReceive(ticker) { _ in
            let mic = Permissions.microphone
            let access = Permissions.accessibility

            if access == .granted && accessibilityState != .granted {
                controller.refreshHotkey()
            }
            if mic != micState { micState = mic }
            if access != accessibilityState { accessibilityState = access }
        }
    }

    // MARK: - Hero

    /// The centrepiece. The rune sits in the middle and answers your voice,
    /// so the first thing anyone sees on this tab is the thing that listens.
    private var hero: some View {
        VStack(spacing: Space.md) {
            VoiceRune(size: 96, listening: controller.phase == .listening)
                .padding(.top, Space.xs)

            VStack(spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Text("Hold")
                        .font(.incantLead)
                        .foregroundColor(Theme.textSecondary)
                    KeyCap(text: settings.hotkeyBinding.label)
                    Text("and talk")
                        .font(.incantLead)
                        .foregroundColor(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)

                Text("Let go and your words appear wherever your cursor is.")
                    .font(.incantCallout)
                    .foregroundColor(Theme.textTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LiveWaveform(idle: controller.phase != .listening)
                .frame(width: 240, height: 28)

            StatusPill(text: controller.statusText, color: statusColor)

            // A take that failed outright says why here, next to the status,
            // not down in the refine card where it used to turn up.
            if let error = controller.lastErrorMessage {
                Text(error)
                    .font(.incantCallout)
                    .foregroundColor(Theme.bad)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Space.lg)
        .background(
            ZStack {
                LinearGradient(
                    colors: [Theme.cardRaised, Theme.card],
                    startPoint: .top,
                    endPoint: .bottom
                )
                // The ember behind the rune, the same glow the icon has.
                RadialGradient(
                    colors: [Theme.accentDeep.opacity(controller.phase == .listening ? 0.26 : 0.12), Color.clear],
                    center: UnitPoint(x: 0.5, y: 0.22),
                    startRadius: 0,
                    endRadius: 280
                )
                .animation(.easeOut(duration: 0.3), value: controller.phase)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(Theme.strokeStrong, lineWidth: 1)
        )
    }

    /// The same rule as the sidebar dot, so the two can never disagree.
    private var statusColor: Color {
        switch controller.phase {
        case .failed: return Theme.bad
        case .idle: return controller.isReady ? Theme.good : Theme.warn
        default: return Theme.accent
        }
    }

    // MARK: - Recent

    /// The last few takes, a click away from the clipboard. The usual reason
    /// to open this window is to get back something just said.
    private var recentCard: some View {
        SectionCard(
            title: "Recent",
            systemImage: "clock",
            accessory: {
                Button("See all") { Navigation.shared.tab = .history }
                    .buttonStyle(GhostButtonStyle())
                    .disabled(history.entries.isEmpty)
            }
        ) {
            if history.entries.isEmpty {
                Text(settings.historyRetention == .off
                     ? "History is off, so nothing is kept to show here."
                     : "Your dictations show up here.")
                    .font(.incantCallout)
                    .foregroundColor(Theme.textTertiary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(history.entries.prefix(3).enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { CardDivider() }
                        RecentRow(entry: entry)
                    }
                }
            }
        }
    }

    // MARK: - Permissions

    private var permissionsSection: some View {
        SectionCard(
            title: "Two permissions needed",
            subtitle: "macOS asks before any app can hear you or type for you.",
            systemImage: "lock.shield"
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                PermissionRow(
                    title: "Microphone",
                    detail: micDetail,
                    state: micState,
                    actionTitle: micState == .notDetermined ? "Allow" : "Open System Settings"
                ) {
                    if micState == .notDetermined {
                        Task {
                            await Permissions.requestMicrophone()
                            await MainActor.run { micState = Permissions.microphone }
                        }
                    } else {
                        Permissions.openMicrophoneSettings()
                    }
                }

                CardDivider()

                PermissionRow(
                    title: "Accessibility",
                    detail: "Lets Incant notice your key in any app and paste your words. Turn on Incant in System Settings > Privacy & Security > Accessibility.",
                    state: accessibilityState,
                    actionTitle: "Open System Settings"
                ) {
                    Permissions.promptForAccessibility()
                    Permissions.openAccessibilitySettings()
                }

                if settings.hotkeyBinding.modifiers.contains(.fn) {
                    CardDivider()
                    HStack(alignment: .center, spacing: Space.sm) {
                        Image(systemName: "info.circle")
                            .font(.incantCallout)
                            .foregroundColor(Theme.textTertiary)
                        Text("If the globe key opens the emoji picker, set System Settings > Keyboard > \"Press globe key to\" to \"Do Nothing\".")
                            .font(.incantCallout)
                            .foregroundColor(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Keyboard Settings") { Permissions.openKeyboardSettings() }
                            .buttonStyle(GhostButtonStyle())
                    }
                }
            }
        }
    }

    private var micDetail: String {
        switch micState {
        case .granted: return "Incant can hear you."
        case .notDetermined: return "macOS has not asked yet. Click Allow, or hold your key once."
        case .denied: return "Turn on Incant in System Settings > Privacy & Security > Microphone."
        }
    }

    private var keyProblemRow: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.incantBody)
                .foregroundColor(Theme.warn)
            Text("Incant is not listening for your key right now.")
                .font(.incantBody)
                .foregroundColor(Theme.textSecondary)
            Spacer(minLength: 0)
            Button("Restart") { controller.refreshHotkey() }
                .buttonStyle(GhostButtonStyle())
        }
        .cardStyle()
    }

    // MARK: - Refine

    private var refineCard: some View {
        SectionCard(
            title: "Refine my words",
            subtitle: "Removes ums, repeated words and false starts, and fixes punctuation.",
            systemImage: "sparkles",
            accessory: {
                Toggle("Refine my words", isOn: $settings.cleanupEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                    .accessibilityLabel("Refine my words")
            }
        ) {
            if settings.cleanupEnabled && !settings.cleanupIsActive {
                HStack(alignment: .center, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.incantCallout)
                        .foregroundColor(Theme.warn)
                    Text(settings.cleanupEngine == .onDevice
                         ? "Apple Intelligence is off, so your words are pasted as you said them. Turn it on in System Settings."
                         : "Your AI service is not set up yet, so your words are pasted as you said them.")
                        .font(.incantCallout)
                        .foregroundColor(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Settings") { Navigation.shared.tab = .settings }
                        .buttonStyle(GhostButtonStyle())
                }
            }

            if let note = controller.lastRefineMessage {
                Text(note)
                    .font(.incantCallout)
                    .foregroundColor(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Diagnostics

    /// Out of the way unless something is actually wrong. A quiet link is all
    /// most people should ever see of this.
    private var diagnosticsSection: some View {
        Group {
            if isHealthy && !showDiagnostics {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Button("Diagnostics") { showDiagnostics = true }
                        .buttonStyle(.plain)
                        .font(.incantCaption)
                        .foregroundColor(Theme.textTertiary)
                }
            } else {
                diagnosticsCard
            }
        }
    }

    private var diagnosticsCard: some View {
        SectionCard(
            title: "Key listener",
            subtitle: isHealthy ? "Everything is working." : "Something is in the way.",
            systemImage: "dot.radiowaves.left.and.right"
        ) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HeldKeysRow()
                diagnosticRow("Dictation key", settings.hotkeyBinding.label, ok: true)
                diagnosticRow("Listener", controller.watcherStatus, ok: controller.hotkeyIsActive)
                diagnosticRow(
                    "Accessibility",
                    accessibilityState == .granted ? "Granted" : "Not granted",
                    ok: accessibilityState == .granted
                )

                if controller.secureInputActive {
                    diagnosticRow("Secure input", "Another app is holding it", ok: false)
                }
                if bindingNeedsSwallowing && !controller.canSwallowKeys {
                    diagnosticRow("Key passthrough", "This key will also type into the app", ok: false)
                }

                Text(diagnosticHint)
                    .font(.incantCallout)
                    .foregroundColor(isHealthy ? Theme.textTertiary : Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.xxs)

                HStack(spacing: Space.xs) {
                    if !isHealthy {
                        Button("Open Accessibility Settings") { Permissions.openAccessibilitySettings() }
                            .buttonStyle(GhostButtonStyle())
                        Button("Restart listener") { controller.refreshHotkey() }
                            .buttonStyle(GhostButtonStyle())
                        Button("Reset and ask again") { repairAccessibility() }
                            .buttonStyle(AccentButtonStyle())
                    } else {
                        Button("Hide") { showDiagnostics = false }
                            .buttonStyle(GhostButtonStyle())
                        Button("Show the log") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: DebugLog.path)])
                        }
                        .buttonStyle(GhostButtonStyle())
                        .disabled(DebugLog.path == "unavailable")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, Space.xxs)
            }
        }
    }

    /// Nothing standing between a held key and pasted text.
    private var isHealthy: Bool {
        controller.hotkeyIsActive
            && accessibilityState == .granted
            && !controller.secureInputActive
            && !(bindingNeedsSwallowing && !controller.canSwallowKeys)
    }

    /// A binding with an ordinary key has to be kept out of the app underneath,
    /// which only the event tap can do.
    private var bindingNeedsSwallowing: Bool {
        settings.hotkeyBinding.keyCode != nil && !settings.hotkeyBinding.keyIsModifier
    }

    /// Accessibility is unreliable for apps living on a synced volume.
    private var runningFromRiskyLocation: Bool {
        let path = Bundle.main.bundleURL.path
        if path.hasPrefix("/Applications") { return false }
        let markers = ["My Drive", "Google Drive", "Dropbox", "OneDrive", "CloudStorage", "iCloud Drive"]
        return markers.contains { path.contains($0) }
    }

    private var diagnosticHint: String {
        let keys = settings.hotkeyBinding.label

        if controller.secureInputActive {
            return "Another app has secure input turned on, which blocks keyboard listeners across the whole Mac. It is usually a focused password field or a keyboard utility such as Logi Options. Close that window or quit that app."
        }
        if !controller.hotkeyIsActive {
            return "The listener is not running. Press Restart listener."
        }
        if accessibilityState != .granted {
            return "Incant can read your keys, so recording works, but pasting needs Accessibility. Turn it on and dictation works end to end."
        }
        if bindingNeedsSwallowing && !controller.canSwallowKeys {
            return "The event tap is not running, and it is the only thing that can stop \(keys) from also typing into the app you are in. Pick a shortcut made only of modifier keys instead, such as Control Option."
        }
        if runningFromRiskyLocation {
            return "Incant is running from a cloud synced folder, where macOS is unreliable about Accessibility. Move Incant.app into Applications and open it from there."
        }
        return "Hold \(keys) and the first row should show them."
    }

    private func diagnosticRow(_ label: String, _ value: String, ok: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text(label)
                .font(.incantCallout)
                .foregroundColor(Theme.textTertiary)
                .frame(width: 110, alignment: .leading)

            Circle()
                .fill(ok ? Theme.good : Theme.warn)
                .frame(width: 6, height: 6)

            Text(value)
                .font(.incantMono)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
    }

    private func repairAccessibility() {
        Permissions.resetAccessibilityPermission()
        Permissions.promptForAccessibility()
        Permissions.openAccessibilitySettings()
        controller.refreshHotkey()
    }

    // MARK: - Stats

    /// Read from the store's running totals, not counted up from History,
    /// so a history limit does not wind them back.
    private var statsRow: some View {
        HStack(spacing: Space.md) {
            StatTile(value: history.todayTakes.formatted(), label: "Today")
            StatTile(value: history.stats.words.formatted(), label: "Words")
            StatTile(value: timeSaved, label: "Time saved")
                .help("Against typing the same words at 40 words a minute.")
            StatTile(value: history.stats.takes.formatted(), label: "All time")
        }
    }

    private var timeSaved: String {
        guard history.stats.takes > 0 else { return "--" }
        let minutes = history.stats.savedSeconds / 60
        if minutes < 1 { return "under 1 min" }
        if minutes < 90 { return "\(Int(minutes.rounded())) min" }
        return String(format: "%.1f hr", minutes / 60)
    }
}

// MARK: - Pieces

struct PermissionRow: View {
    var title: String
    var detail: String
    var state: PermissionState
    var actionTitle: String
    var action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Space.sm) {
            Image(systemName: state == .granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 14))
                .foregroundColor(state == .granted ? Theme.good : Theme.warn)
                .frame(width: 18)

            FieldLabel(title, detail)

            Spacer(minLength: Space.sm)

            if state != .granted {
                Button(actionTitle, action: action)
                    .buttonStyle(AccentButtonStyle())
            }
        }
    }
}

struct StatTile: View {
    var value: String
    var label: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(value)
                .font(.incantStat)
                .foregroundColor(Theme.text)
            Text(label)
                .font(.incantCaption)
                .foregroundColor(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}

/// The one diagnostics row that follows the keyboard live. On its own so a
/// Shift press somewhere else on the Mac redraws this line and nothing more.
private struct HeldKeysRow: View {
    @ObservedObject private var keys = LiveKeys.shared

    init() {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text("Keys held now")
                .font(.incantCallout)
                .foregroundColor(Theme.textTertiary)
                .frame(width: 110, alignment: .leading)

            Circle()
                .fill(keys.held != "none held" ? Theme.good : Theme.warn)
                .frame(width: 6, height: 6)

            Text(keys.held)
                .font(.incantMono)
                .foregroundColor(Theme.textSecondary)

            Spacer(minLength: 0)
        }
    }
}

/// One line of the Recent card: the words, when, and a copy button.
private struct RecentRow: View {
    let entry: DictationEntry

    @State private var copied = false

    private static let timeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    var body: some View {
        HStack(alignment: .center, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(entry.finalText)
                    .font(.incantBody)
                    .foregroundColor(Theme.text)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(RecentRow.timeFormatter.localizedString(for: entry.date, relativeTo: Date()) + "  in " + entry.targetApp)
                    .font(.incantCaption)
                    .foregroundColor(Theme.textTertiary)
                    .lineLimit(1)
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.finalText, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(IconButtonStyle())
            .help("Copy")
            .accessibilityLabel("Copy this dictation")
        }
        .padding(.vertical, Space.xs)
    }
}
