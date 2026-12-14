import SwiftUI
import AppKit
import Combine

/// The welcome, shown in place of the tabs until it is finished or skipped.
///
/// Three steps and nothing else: let Incant hear you, let it type for you,
/// then say one sentence and watch it land. The last step is the point. By
/// the time the tabs appear the person has already dictated once, so they
/// know what the app does and that it works on their Mac.
///
/// The last step also waits for Apple's speech model. macOS fetches it the
/// first time a language is used, and a practice take made before it has
/// arrived can only fail, so the practice box appears once the model has.
struct OnboardingView: View {

    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var controller = DictationController.shared
    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var speech = SpeechModel.shared

    private enum Step: Int, CaseIterable {
        case microphone
        case accessibility
        case tryIt
    }

    @State private var step: Step = .microphone
    @State private var micState: PermissionState = Permissions.microphone
    @State private var accessState: PermissionState = Permissions.accessibility
    @State private var takesAtStart = 0
    @State private var sample = ""
    @State private var languages: [AppleTranscriber.LanguageChoice] = []
    @FocusState private var sampleFocused: Bool

    private let ticker = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    init() {}

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: Space.xl)

            VStack(spacing: Space.lg) {
                VoiceRune(size: 112, listening: controller.phase == .listening)

                VStack(spacing: Space.xs) {
                    Text(title)
                        .font(.incantDisplay)
                        .foregroundColor(Theme.text)
                        .multilineTextAlignment(.center)
                    Text(detail)
                        .font(.incantLead)
                        .foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                stepBody
                    .frame(minHeight: 150, alignment: .top)
            }
            .frame(maxWidth: 480)
            .id(step)
            .transition(.opacity)

            Spacer(minLength: Space.lg)

            HStack(spacing: Space.xs) {
                ForEach(Step.allCases, id: \.rawValue) { item in
                    Capsule()
                        .fill(item == step ? Theme.accent : Theme.fillStrong)
                        .frame(width: item == step ? 20 : 6, height: 6)
                }
            }
            .accessibilityHidden(true)
            .padding(.bottom, Space.lg)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, Space.lg)
        .background(
            ZStack {
                Theme.background
                RadialGradient(
                    colors: [Theme.accentDeep.opacity(0.16), Color.clear],
                    center: UnitPoint(x: 0.5, y: 0.3),
                    startRadius: 0,
                    endRadius: 420
                )
            }
        )
        .onAppear {
            takesAtStart = history.stats.takes
            step = firstUnfinishedStep
            // In case the welcome is on screen before the usual check after
            // launch has begun.
            speech.start()
        }
        .onReceive(ticker) { _ in refreshPermissions() }
        .task {
            if languages.isEmpty {
                languages = await AppleTranscriber.languageChoices()
            }
        }
    }

    // MARK: - Words

    private var speechIsReady: Bool { speech.state == .ready }

    private var title: String {
        switch step {
        case .microphone: return "Speak, and it is written"
        case .accessibility: return "Let Incant type for you"
        case .tryIt:
            guard speechIsReady else { return speechTitle }
            return didDictate ? "That is all there is to it" : "Try it"
        }
    }

    private var detail: String {
        switch step {
        case .microphone:
            return "Incant turns your voice into text in any app. It listens only while you hold your key, and your voice never leaves this Mac."
        case .accessibility:
            return "macOS calls this Accessibility. It lets Incant notice your key in any app and paste your words where your cursor is."
        case .tryIt:
            guard speechIsReady else { return speechDetail }
            return didDictate
                ? "Hold the same key in any app, any time. Incant waits in your menu bar."
                : "Hold \(settings.hotkeyBinding.label), say a sentence, and let go."
        }
    }

    private var speechTitle: String {
        switch speech.state {
        case .checking, .downloading, .ready: return "Getting the speech model"
        case .unsupportedLanguage: return "Pick a language"
        case .unavailable: return "This Mac cannot dictate"
        case .failed: return "The speech model did not download"
        }
    }

    private var speechDetail: String {
        switch speech.state {
        case .checking, .downloading, .ready:
            return "macOS is fetching Apple's speech model for your language. It happens once and needs the internet."
        case .unsupportedLanguage(let name):
            return "Apple's speech model does not cover \(name) yet. Choose the language you will dictate in."
        case .unavailable:
            return "Apple's speech model does not run on this Mac, so Incant has nothing to listen with here."
        case .failed(let message):
            return "Check your internet connection and try again. \(message)"
        }
    }

    // MARK: - Steps

    @ViewBuilder
    private var stepBody: some View {
        switch step {
        case .microphone:
            VStack(spacing: Space.sm) {
                Button(micState == .denied ? "Open System Settings" : "Allow the microphone") {
                    allowMicrophone()
                }
                .buttonStyle(AccentButtonStyle())
                .keyboardShortcut(.defaultAction)

                if micState == .denied {
                    hint("Turn on Incant under Privacy & Security > Microphone, then come back.")
                }
                skipButton("Not now")
            }

        case .accessibility:
            VStack(spacing: Space.sm) {
                Button("Open System Settings") {
                    Permissions.promptForAccessibility()
                    Permissions.openAccessibilitySettings()
                }
                .buttonStyle(AccentButtonStyle())
                .keyboardShortcut(.defaultAction)

                hint("Turn on Incant in the list. This screen moves on by itself once you do.")
                skipButton("Not now")
            }

        case .tryIt:
            if speechIsReady {
                practice
            } else {
                speechBody
            }
        }
    }

    /// The box to dictate one sentence into.
    private var practice: some View {
        VStack(spacing: Space.sm) {
            TextEditor(text: $sample)
                .font(.incantBody)
                .foregroundColor(Theme.text)
                .scrollContentBackground(.hidden)
                .focused($sampleFocused)
                .padding(Space.xs)
                .frame(height: 84)
                .background(
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous).fill(Theme.field)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                        .strokeBorder(
                            controller.phase == .listening ? Theme.accent.opacity(0.7) : Theme.strokeStrong,
                            lineWidth: 1
                        )
                )
                .overlay(alignment: .topLeading) {
                    if sample.isEmpty {
                        Text("Your words land here.")
                            .font(.incantBody)
                            .foregroundColor(Theme.textTertiary)
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, Space.xs)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Practice box")

            if didDictate {
                Button("Start using Incant") { finish() }
                    .buttonStyle(AccentButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Skip the practice") { finish() }
                    .buttonStyle(GhostButtonStyle())
            }
        }
        .onAppear {
            // Focus a beat later. Asking in the same pass as the view
            // appearing is ignored.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { sampleFocused = true }
        }
    }

    /// What stands in for the practice box until the speech model is here.
    @ViewBuilder
    private var speechBody: some View {
        switch speech.state {
        case .checking, .ready:
            VStack(spacing: Space.sm) {
                ProgressView()
                    .controlSize(.small)
                skipButton("Skip for now")
            }

        case .downloading(let fraction):
            VStack(spacing: Space.sm) {
                downloadBar(fraction)
                Text("\(Int(fraction * 100)) percent")
                    .font(.incantCallout)
                    .foregroundColor(Theme.textTertiary)
                skipButton("Skip for now")
            }

        case .unsupportedLanguage:
            VStack(spacing: Space.sm) {
                Picker("Language", selection: $settings.languageCode) {
                    Text("Choose a language").tag(settings.languageCode)
                    ForEach(languages) { language in
                        Text(language.name).tag(language.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()

                skipButton("Skip for now")
            }

        case .unavailable:
            Button("Close the welcome") { finish() }
                .buttonStyle(GhostButtonStyle())

        case .failed:
            VStack(spacing: Space.sm) {
                Button("Try again") { speech.retry() }
                    .buttonStyle(AccentButtonStyle())
                skipButton("Skip for now")
            }
        }
    }

    private func downloadBar(_ fraction: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.fillStrong)
                Capsule()
                    .fill(Theme.levelGradient)
                    .frame(width: max(8, geo.size.width * CGFloat(min(max(fraction, 0), 1))))
            }
        }
        .frame(width: 280, height: 6)
        .accessibilityLabel("Download progress")
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.incantCallout)
            .foregroundColor(Theme.textTertiary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func skipButton(_ title: String) -> some View {
        Button(title) { advance() }
            .buttonStyle(.plain)
            .font(.incantCallout)
            .foregroundColor(Theme.textTertiary)
    }

    // MARK: - Moving along

    /// Counted from the running totals, not from History, so the welcome
    /// still notices a first dictation when history is switched off.
    private var didDictate: Bool {
        history.stats.takes > takesAtStart
    }

    /// Skips whatever is already granted, so nobody is asked twice.
    private var firstUnfinishedStep: Step {
        if Permissions.microphone != .granted { return .microphone }
        if Permissions.accessibility != .granted { return .accessibility }
        return .tryIt
    }

    private func go(to next: Step) {
        guard next != step else { return }
        withAnimation(.easeOut(duration: 0.25)) { step = next }
    }

    private func advance() {
        switch step {
        case .microphone:
            go(to: Permissions.accessibility == .granted ? .tryIt : .accessibility)
        case .accessibility:
            go(to: .tryIt)
        case .tryIt:
            finish()
        }
    }

    private func finish() {
        settings.setupDone = true
    }

    private func allowMicrophone() {
        if micState == .notDetermined {
            Task {
                await Permissions.requestMicrophone()
                await MainActor.run { refreshPermissions() }
            }
        } else {
            Permissions.openMicrophoneSettings()
        }
    }

    /// Runs once a second. A permission granted in System Settings moves the
    /// welcome forward without the person having to come back and click.
    private func refreshPermissions() {
        let mic = Permissions.microphone
        let access = Permissions.accessibility

        if access == .granted && accessState != .granted {
            controller.refreshHotkey()
        }
        if mic != micState { micState = mic }
        if access != accessState { accessState = access }

        if step == .microphone && mic == .granted { advance() }
        if step == .accessibility && access == .granted { advance() }
    }
}
