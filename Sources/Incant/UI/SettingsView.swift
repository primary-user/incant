import SwiftUI
import AppKit
import ServiceManagement

struct SettingsView: View {

    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var controller = DictationController.shared
    @ObservedObject private var speech = SpeechModel.shared

    @State private var checkingForUpdate = false
    @State private var updateOutcome: UpdateChecker.Outcome?
    /// A history limit waiting on a yes, because it would erase something.
    @State private var pendingRetention: AppSettings.HistoryRetention?

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    /// The instructions are for tinkerers. Most people never need to see them,
    /// so they stay folded away until asked for.
    @State private var editingInstructions = false
    /// Filled in once from the speech model, for the Language menu.
    @State private var languages: [AppleTranscriber.LanguageChoice] = []
    @State private var testingService = false
    /// nil before any test. Empty means the service answered.
    @State private var serviceTestResult: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                dictationCard
                DictionaryCard()
                refiningCard
                generalCard
                dataCard
            }
            .pageColumn()
            .padding(.bottom, Space.lg)
        }
        .task {
            if languages.isEmpty {
                languages = await AppleTranscriber.languageChoices()
            }
        }
    }

    // MARK: - Dictation

    private var dictationCard: some View {
        SectionCard(
            title: "Dictation",
            subtitle: "How you start and stop, and how Incant hears you.",
            systemImage: "keyboard"
        ) {
            VStack(alignment: .leading, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    FieldLabel(
                        "Dictation key",
                        "Hold it to talk, let go to paste. Press Escape while holding to cancel."
                    )

                    HotkeyRecorder(binding: $settings.hotkeyBinding)
                        .onChange(of: settings.hotkeyBinding) { _ in
                            controller.refreshHotkey()
                        }

                    if let advice = settings.hotkeyBinding.advice {
                        Text(advice)
                            .font(.incantCallout)
                            .foregroundColor(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                CardDivider()

                VStack(alignment: .leading, spacing: Space.sm) {
                    FieldLabel("Start listening", settings.micReadiness.detail)
                    Picker("Start listening", selection: $settings.micReadiness) {
                        ForEach(AppSettings.MicReadiness.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                CardDivider()

                HStack(alignment: .center, spacing: Space.md) {
                    FieldLabel(
                        "Language",
                        "The language you dictate in. Automatic follows your Mac."
                    )
                    Spacer(minLength: Space.md)
                    // A menu of what the speech model can actually do. This
                    // was a free text box, and a mistyped code failed every
                    // take until someone worked out why.
                    Picker("Language", selection: $settings.languageCode) {
                        Text("Automatic").tag("")
                        if languageIsUnlisted {
                            Text(settings.languageCode).tag(settings.languageCode)
                        }
                        ForEach(languages) { language in
                            Text(language.name).tag(language.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                CardDivider()

                speechRow
            }
        }
    }

    // MARK: - Speech model

    /// Says where Apple's speech model stands for the chosen language. It
    /// used to say "Ready" whenever the Mac could run the model at all, even
    /// while the language was still downloading or was not covered.
    private var speechRow: some View {
        HStack(alignment: .center, spacing: Space.md) {
            FieldLabel("Speech recognition", speechDetail)
            Spacer(minLength: Space.md)
            if case .failed = speech.state {
                Button("Try again") { speech.retry() }
                    .buttonStyle(GhostButtonStyle())
            }
            StatusPill(text: speechLabel, color: speechColor)
        }
    }

    private var speechLabel: String {
        switch speech.state {
        case .checking: return "Checking"
        case .ready: return "Ready"
        case .downloading(let fraction): return "Downloading \(Int(fraction * 100))%"
        case .unsupportedLanguage: return "Not supported"
        case .unavailable: return "Unavailable"
        case .failed: return "Download failed"
        }
    }

    private var speechColor: Color {
        switch speech.state {
        case .ready: return Theme.good
        case .checking, .downloading: return Theme.accent
        case .failed: return Theme.warn
        case .unsupportedLanguage, .unavailable: return Theme.bad
        }
    }

    private var speechDetail: String {
        switch speech.state {
        case .checking, .ready:
            return "Apple's speech model, running on this Mac. Nothing is uploaded."
        case .downloading:
            return "macOS is fetching the speech model for this language. It happens once."
        case .unsupportedLanguage(let name):
            return "Apple's speech model does not cover \(name) yet. Pick another language above."
        case .unavailable:
            return "This Mac cannot run Apple's speech model, so dictation is unavailable here."
        case .failed(let message):
            return "The speech model did not download. Check your connection. \(message)"
        }
    }

    /// A language saved before the menu existed, typed by hand as a short
    /// code. Kept as its own menu item so the picker always has a match.
    private var languageIsUnlisted: Bool {
        let code = settings.languageCode
        return !code.isEmpty && !languages.contains { $0.id == code }
    }

    // MARK: - Refining

    private var refiningCard: some View {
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
            VStack(alignment: .leading, spacing: Space.md) {
                engineSection
                CardDivider()
                instructionsSection
            }
            // Still visible when refining is off, so the options can be
            // read, but plainly not in effect.
            .disabled(!settings.cleanupEnabled)
            .opacity(settings.cleanupEnabled ? 1 : 0.5)
        }
    }

    private var engineSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .center, spacing: Space.md) {
                FieldLabel("Refine with", settings.cleanupEngine.detail)
                Spacer(minLength: Space.md)
                Picker("Refine with", selection: $settings.cleanupEngine) {
                    ForEach(AppSettings.CleanupEngine.allCases) { engine in
                        Text(engine.title).tag(engine)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            if settings.cleanupEngine == .onDevice && !AppSettings.onDeviceCleanupAvailable {
                warning("Apple Intelligence is not ready on this Mac, so your words are pasted as you said them. Turn it on in System Settings > Apple Intelligence & Siri.")
            }

            if settings.cleanupEngine == .custom {
                serviceSection
                    .padding(.top, Space.xxs)
            }

            privacyNote
        }
    }

    /// One line of fine print saying where the words go. The details live in
    /// Help; people who pick an AI service know what an API call is.
    private var privacyNote: some View {
        let local = settings.cleanupEngine == .onDevice || settings.aiProvider == .ollama
        let text = local
            ? "Refining runs on this Mac. Nothing is sent anywhere."
            : "With an AI service, Incant connects to \(settings.aiProvider.serviceName) and sends it the text of each take to refine. Your audio, history and dictionary stay on this Mac."

        return HStack(alignment: .firstTextBaseline, spacing: Space.xxs) {
            Image(systemName: local ? "lock.fill" : "arrow.up.right")
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .font(.incantCaption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(Theme.textTertiary)
        .accessibilityElement(children: .combine)
    }

    // MARK: - AI service

    /// Choosing a service fills in everything but the key. Only Other asks
    /// for an address.
    private var serviceSection: some View {
        let provider = settings.aiProvider

        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(alignment: .center, spacing: Space.md) {
                FieldLabel("Service", provider.detail)
                Spacer(minLength: Space.md)
                Picker("Service", selection: $settings.aiProvider) {
                    ForEach(AIProvider.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }

            if provider == .other {
                VStack(alignment: .leading, spacing: Space.xs) {
                    FieldLabel(
                        "Service address",
                        "The part before /chat/completions, such as https://api.example.com/v1."
                    )
                    PlainField(placeholder: "https://api.example.com/v1", text: $settings.customBaseURL, monospaced: true)
                }
            }

            if provider == .gemini {
                HStack(alignment: .center, spacing: Space.md) {
                    FieldLabel("Model", "Flash-Lite is the fastest.")
                    Spacer(minLength: Space.md)
                    Picker("Model", selection: $settings.customModel) {
                        ForEach(AIProvider.geminiModels, id: \.id) { model in
                            Text(model.title).tag(model.id)
                        }
                        if !AIProvider.geminiModels.contains(where: { $0.id == settings.customModel }) {
                            Text(settings.customModel.isEmpty ? "Choose a model" : settings.customModel)
                                .tag(settings.customModel)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            } else {
                VStack(alignment: .leading, spacing: Space.xs) {
                    FieldLabel("Model", "The name the service gives the model you want.")
                    PlainField(placeholder: provider.modelPlaceholder, text: $settings.customModel, monospaced: true)
                        .frame(maxWidth: 360)
                }
            }

            if provider.needsKey || provider == .other {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                        FieldLabel(
                            "API key",
                            provider.needsKey
                                ? "Kept in your Keychain."
                                : "Optional. Kept in your Keychain."
                        )
                        Spacer(minLength: Space.sm)
                        if let page = provider.keyPage {
                            Button(provider == .gemini ? "Get a free key" : "Get a key") {
                                NSWorkspace.shared.open(page)
                            }
                            .buttonStyle(GhostButtonStyle())
                        }
                    }
                    KeyField(placeholder: "Paste your \(provider.serviceName) key", text: $settings.customKey)
                }
            }

            if let problem = settings.customEndpointProblem {
                warning(problem + " Until then, your words paste unrefined.")
            } else {
                serviceTestRow
            }
        }
        // A test result belongs to the service it tested.
        .onChange(of: settings.aiProvider) { _ in serviceTestResult = nil }
    }

    /// Proves the address, model and key before a real dictation depends on
    /// them. Without it a typo only showed up as an unrefined paste.
    private var serviceTestRow: some View {
        HStack(alignment: .center, spacing: Space.sm) {
            Button(testingService ? "Testing" : "Test the service") {
                testService()
            }
            .buttonStyle(GhostButtonStyle())
            .disabled(testingService)

            if let result = serviceTestResult, !testingService {
                if result.isEmpty {
                    HStack(spacing: Space.xxs) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.incantCallout)
                        Text("It answered. You are set.")
                            .font(.incantCallout)
                    }
                    .foregroundColor(Theme.good)
                } else {
                    Text(result)
                        .font(.incantCallout)
                        .foregroundColor(Theme.bad)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func testService() {
        let endpoint = settings.customEndpoint
        testingService = true
        serviceTestResult = nil
        Task {
            let problem = await CustomCleanup.test(endpoint: endpoint)
            await MainActor.run {
                serviceTestResult = problem ?? ""
                testingService = false
            }
        }
    }

    private var instructionsSection: some View {
        let engine = settings.cleanupEngine
        let isCustom = settings.promptIsCustom(for: engine)

        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .center, spacing: Space.md) {
                FieldLabel(
                    "Instructions",
                    engine == .onDevice
                        ? "What Incant tells Apple's model. Kept short on purpose, because a small model copies long examples."
                        : "What Incant sends your AI service before your words, word for word."
                )
                Spacer(minLength: Space.md)
                Button(editingInstructions ? "Done" : "Edit") {
                    withAnimation(.easeOut(duration: 0.18)) { editingInstructions.toggle() }
                }
                .buttonStyle(GhostButtonStyle())
            }

            if editingInstructions {
                TextEditor(text: promptBinding)
                    .font(.incantMono)
                    .foregroundColor(Theme.text)
                    .scrollContentBackground(.hidden)
                    .padding(Space.xs)
                    .frame(minHeight: 180)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous).fill(Theme.field)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                            .strokeBorder(Theme.stroke, lineWidth: 1)
                    )

                HStack(spacing: Space.sm) {
                    Button("Restore default") { settings.restoreDefaultPrompt(for: engine) }
                        .buttonStyle(GhostButtonStyle())
                        .disabled(!isCustom)
                    Text(isCustom ? "Using your own instructions" : "Using the default instructions")
                        .font(.incantCallout)
                        .foregroundColor(Theme.textTertiary)
                    Spacer(minLength: 0)
                }
            } else if isCustom {
                Text("Using your own instructions.")
                    .font(.incantCallout)
                    .foregroundColor(Theme.accentInk)
            }
        }
    }

    /// The editor shows the instructions for whichever engine is picked, since
    /// each one keeps its own.
    private var promptBinding: Binding<String> {
        Binding(
            get: { settings.prompt(for: settings.cleanupEngine) },
            set: { newValue in
                switch settings.cleanupEngine {
                case .onDevice: settings.onDevicePrompt = newValue
                case .custom: settings.cleanupPrompt = newValue
                }
            }
        )
    }

    // MARK: - General

    private var generalCard: some View {
        SectionCard(
            title: "General",
            subtitle: "How Incant looks and behaves.",
            systemImage: "gearshape"
        ) {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(alignment: .center, spacing: Space.md) {
                    FieldLabel("Appearance", "System follows your Mac's light or dark setting.")
                    Spacer(minLength: Space.md)
                    Picker("Appearance", selection: $settings.appearance) {
                        ForEach(AppSettings.Appearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                CardDivider()

                SwitchRow(
                    title: "Show my words as I speak",
                    detail: "The floating panel fills with your words while you hold the key.",
                    isOn: $settings.showLiveWords
                )

                CardDivider()

                SwitchRow(
                    title: "Play sounds",
                    detail: "A soft sound when dictation starts and stops.",
                    isOn: $settings.playSounds
                )

                CardDivider()

                SwitchRow(
                    title: "Open at login",
                    detail: "Incant waits in the menu bar, ready when you are.",
                    isOn: $launchAtLogin
                )
                .onChange(of: launchAtLogin) { newValue in
                    setLaunchAtLogin(newValue)
                }

                if let launchError {
                    warning(launchError)
                }

                CardDivider()

                updatesRow
            }
        }
    }

    // MARK: - Updates

    /// Incant never checks by itself. One click, one plain read of the
    /// project's public release page, and the answer shown here.
    private var updatesRow: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .center, spacing: Space.md) {
                FieldLabel(
                    "Updates",
                    "You have version \(UpdateChecker.currentVersion). Checking asks GitHub, and only when you click."
                )
                Spacer(minLength: Space.md)
                Button(checkingForUpdate ? "Checking" : "Check for updates") {
                    checkForUpdate()
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(checkingForUpdate)
            }

            if let outcome = updateOutcome, !checkingForUpdate {
                updateResult(outcome)
            }
        }
    }

    @ViewBuilder
    private func updateResult(_ outcome: UpdateChecker.Outcome) -> some View {
        switch outcome {
        case .upToDate:
            note("You have the latest version.", symbol: "checkmark.circle.fill", color: Theme.good)
        case .available(let version, let page):
            HStack(alignment: .center, spacing: Space.sm) {
                note("Version \(version) is out.", symbol: "arrow.down.circle.fill", color: Theme.accentInk)
                Button("Get it") { NSWorkspace.shared.open(page) }
                    .buttonStyle(AccentButtonStyle())
                Spacer(minLength: 0)
            }
        case .noReleases:
            note("No release has been published yet.", symbol: "info.circle", color: Theme.textTertiary)
        case .failed(let message):
            warning(message)
        }
    }

    private func note(_ message: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Image(systemName: symbol)
                .font(.incantCallout)
            Text(message)
                .font(.incantCallout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(color)
    }

    private func checkForUpdate() {
        checkingForUpdate = true
        updateOutcome = nil
        Task {
            let outcome = await UpdateChecker.check()
            await MainActor.run {
                updateOutcome = outcome
                checkingForUpdate = false
            }
        }
    }

    // MARK: - Data

    private var dataCard: some View {
        SectionCard(
            title: "Your data",
            subtitle: "Everything stays on this Mac unless you set up an AI service.",
            systemImage: "internaldrive"
        ) {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(alignment: .center, spacing: Space.md) {
                    FieldLabel(
                        "Keep history",
                        settings.historyRetention == .off
                            ? "Nothing you dictate is saved. The totals on the Dictate tab still count."
                            : "What you dictate is saved in a file on this Mac, so you can copy it again later."
                    )
                    Spacer(minLength: Space.md)
                    Picker("Keep history", selection: retentionBinding) {
                        ForEach(AppSettings.HistoryRetention.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                CardDivider()

                HStack(spacing: Space.sm) {
                    Text(HistoryStore.shared.storageLocation.path)
                        .font(.incantMono)
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: Space.sm)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([HistoryStore.shared.storageLocation])
                    }
                    .buttonStyle(GhostButtonStyle())
                }
            }
        }
        .alert(
            "Erase saved dictations?",
            isPresented: Binding(
                get: { pendingRetention != nil },
                set: { showing in if !showing { pendingRetention = nil } }
            )
        ) {
            Button("Erase", role: .destructive) {
                if let choice = pendingRetention { settings.historyRetention = choice }
                pendingRetention = nil
            }
            Button("Cancel", role: .cancel) { pendingRetention = nil }
        } message: {
            Text(erasePrompt)
        }
    }

    /// A limit that would erase something asks first. One that erases
    /// nothing just takes effect.
    private var retentionBinding: Binding<AppSettings.HistoryRetention> {
        Binding(
            get: { settings.historyRetention },
            set: { choice in
                if HistoryStore.shared.countErased(by: choice) > 0 {
                    pendingRetention = choice
                } else {
                    settings.historyRetention = choice
                }
            }
        )
    }

    private var erasePrompt: String {
        guard let choice = pendingRetention else { return "" }
        let count = HistoryStore.shared.countErased(by: choice)
        let noun = count == 1 ? "1 dictation" : "\(count) dictations"
        return "\(choice.title) erases \(noun) from History now. This cannot be undone."
    }

    // MARK: - Helpers

    private func warning(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.incantCaption)
                .foregroundColor(Theme.warn)
            Text(message)
                .font(.incantCallout)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        // Resetting the switch after a failure fires onChange again. Without
        // this guard that second call tried the opposite action and replaced
        // the real error with a confusing one.
        guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchError = nil
        } catch {
            launchError = "macOS would not change the login item. \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
