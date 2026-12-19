import AppKit
import Combine
import Foundation

/// Everything the app remembers. Plain settings live in UserDefaults, the one
/// optional API key lives in the keychain and is written on a short debounce
/// so typing into the field does not hammer the keychain.
///
/// Incant has no required account anywhere. Transcription is always on device,
/// and cleanup is too unless someone points it at an endpoint of their own.
final class AppSettings: ObservableObject {

    static let shared = AppSettings()

    private enum Key {
        static let cleanupEnabled = "cleanupEnabled"
        static let cleanupPrompt = "cleanupPrompt"
        static let onDevicePrompt = "onDeviceCleanupPrompt"
        static let cleanupEngine = "cleanupEngine"
        static let customBaseURL = "customCleanupBaseURL"
        static let customModel = "customCleanupModel"
        static let languageCode = "languageCode"
        static let hotkeyBinding = "hotkeyBinding"
        static let playSounds = "playSounds"
        static let showRawInHistory = "showRawInHistory"
        static let hasSeenWelcome = "hasSeenWelcome"
        static let appearance = "appearance"
        static let micReadiness = "micReadiness"
        static let dictionary = "personalDictionary"
        static let showLiveWords = "showLiveWords"
        static let setupDone = "setupDone"
        static let historyRetention = "historyRetention"
        static let aiProvider = "aiProvider"
    }

    /// Which model does the cleanup pass.
    enum CleanupEngine: String, CaseIterable, Identifiable {
        case onDevice
        case custom

        var id: String { rawValue }

        var title: String {
            switch self {
            case .onDevice: return "On this Mac"
            case .custom: return "AI service"
            }
        }

        var detail: String {
            switch self {
            case .onDevice:
                return "Apple's built in model. Free, private, and works offline. Needs Apple Intelligence turned on."
            case .custom:
                return "Gemini, OpenAI and others, with your own key. Bigger models than Apple's, so they keep your words and your way of talking more faithfully. Your words are sent to that service to be refined."
            }
        }
    }

    /// True when Apple's on device language model can run here right now.
    static var onDeviceCleanupAvailable: Bool { AppleCleanup.isReady }

    /// True when this Mac can transcribe on its own. Without it there is no
    /// dictation at all, so the window says so rather than failing quietly.
    static var transcriptionAvailable: Bool { AppleTranscriber.isSupported }

    private let defaults = UserDefaults.standard

    @Published var cleanupEnabled: Bool {
        didSet { defaults.set(cleanupEnabled, forKey: Key.cleanupEnabled) }
    }

    /// The instructions for a custom endpoint, a full size model that can
    /// take the long prompt with its worked examples.
    @Published var cleanupPrompt: String {
        didSet { defaults.set(cleanupPrompt, forKey: Key.cleanupPrompt) }
    }

    /// The instructions for Apple's on device model. Kept apart from the
    /// endpoint prompt because the small model copies worked examples, and
    /// one shared box meant editing a single word handed it the long prompt.
    @Published var onDevicePrompt: String {
        didSet { defaults.set(onDevicePrompt, forKey: Key.onDevicePrompt) }
    }

    @Published var cleanupEngine: CleanupEngine {
        didSet { defaults.set(cleanupEngine.rawValue, forKey: Key.cleanupEngine) }
    }

    @Published var customBaseURL: String {
        didSet { defaults.set(customBaseURL, forKey: Key.customBaseURL) }
    }

    @Published var customModel: String {
        didSet { defaults.set(customModel, forKey: Key.customModel) }
    }

    @Published var customKey: String {
        didSet { scheduleKeySave() }
    }

    /// Which AI service the AI service option uses. Choosing one fills in
    /// its address and model, and brings back the key saved for it.
    @Published var aiProvider: AIProvider {
        didSet {
            guard aiProvider != oldValue else { return }
            defaults.set(aiProvider.rawValue, forKey: Key.aiProvider)

            // The key typed so far belongs to the service being left.
            pendingKeySave?.cancel()
            pendingKeySave = nil
            KeychainStore.write(customKey, account: oldValue.keychainAccount)

            if aiProvider != .other {
                customBaseURL = aiProvider.baseURL
                customModel = aiProvider.defaultModel
            }
            customKey = KeychainStore.read(aiProvider.keychainAccount)
        }
    }

    /// The service as the client needs it, read on the main thread.
    var customEndpoint: CustomCleanup.Endpoint {
        CustomCleanup.Endpoint(
            baseURL: customBaseURL,
            apiKey: customKey,
            model: customModel,
            serviceName: aiProvider.serviceName,
            extraFields: aiProvider.extraRequestFields
        )
    }

    /// When true the floating panel shows your words as you say them.
    @Published var showLiveWords: Bool {
        didSet { defaults.set(showLiveWords, forKey: Key.showLiveWords) }
    }

    /// False until the welcome steps have been finished or skipped. The
    /// window shows the welcome instead of the tabs while this is false.
    @Published var setupDone: Bool {
        didSet { defaults.set(setupDone, forKey: Key.setupDone) }
    }

    /// Empty string means "use the Mac's language". Otherwise a locale
    /// identifier chosen from the menu in Settings, such as en_US.
    @Published var languageCode: String {
        didSet { defaults.set(languageCode, forKey: Key.languageCode) }
    }

    @Published var hotkeyBinding: HotkeyBinding {
        didSet { persistBinding() }
    }

    @Published var playSounds: Bool {
        didSet { defaults.set(playSounds, forKey: Key.playSounds) }
    }

    /// True when History shows what you originally said rather than the
    /// refined text that was pasted.
    @Published var showRawInHistory: Bool {
        didSet { defaults.set(showRawInHistory, forKey: Key.showRawInHistory) }
    }

    /// Light, dark, or whatever the Mac is set to.
    enum Appearance: String, CaseIterable, Identifiable {
        case system
        case light
        case dark

        var id: String { rawValue }

        var title: String {
            switch self {
            case .system: return "System"
            case .light: return "Light"
            case .dark: return "Dark"
            }
        }

        /// nil hands the choice back to macOS, so the app follows the system
        /// setting live, including an automatic switch at sunset.
        var nsAppearance: NSAppearance? {
            switch self {
            case .system: return nil
            case .light: return NSAppearance(named: .aqua)
            case .dark: return NSAppearance(named: .darkAqua)
            }
        }
    }

    @Published var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Key.appearance)
            applyAppearance()
        }
    }

    /// Every window, the floating panel included, inherits this.
    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    /// How early the microphone opens. Opening it cold has measured anywhere
    /// from 0.2 to 0.9 seconds, so the two ready modes keep it open ahead of
    /// time in exchange for the orange mic dot staying on.
    enum MicReadiness: String, CaseIterable, Identifiable {
        case whileHolding
        case afterUse
        case always

        var id: String { rawValue }

        var title: String {
            switch self {
            case .whileHolding: return "While holding"
            case .afterUse: return "5 min after use"
            case .always: return "Always"
            }
        }

        var detail: String {
            switch self {
            case .whileHolding:
                return "The mic opens when you press. Wait for the sound before you talk."
            case .afterUse:
                return "Instant for 5 minutes after each use. The orange mic dot stays on meanwhile."
            case .always:
                return "Always instant. The orange mic dot stays on, and AirPods drop to call quality."
            }
        }

        /// How long the mic stays open after a take, or nil for no limit.
        var warmSeconds: TimeInterval? {
            switch self {
            case .whileHolding: return 0
            case .afterUse: return 300
            case .always: return nil
            }
        }
    }

    @Published var micReadiness: MicReadiness {
        didSet { defaults.set(micReadiness.rawValue, forKey: Key.micReadiness) }
    }

    // MARK: History

    /// How long finished dictations stay in History. They live in a plain
    /// file on this Mac, so keeping every one for ever is a choice, not a
    /// given.
    enum HistoryRetention: String, CaseIterable, Identifiable {
        case forever
        case days90
        case days30
        case days7
        case off

        var id: String { rawValue }

        var title: String {
            switch self {
            case .forever: return "Keep everything"
            case .days90: return "90 days"
            case .days30: return "30 days"
            case .days7: return "7 days"
            case .off: return "Do not keep"
            }
        }

        /// The age limit in days, or nil where there is no such limit.
        var days: Int? {
            switch self {
            case .days90: return 90
            case .days30: return 30
            case .days7: return 7
            case .forever, .off: return nil
            }
        }
    }

    @Published var historyRetention: HistoryRetention {
        didSet {
            defaults.set(historyRetention.rawValue, forKey: Key.historyRetention)
            HistoryStore.shared.applyRetention(historyRetention)
        }
    }

    // MARK: Dictionary

    @Published private(set) var dictionary: [DictionaryEntry] {
        didSet { persistDictionary() }
    }

    /// Adds a word, or a new "heard as" phrase to a word that is already
    /// there. Matching on the word ignores case, so "incant" and "Incant" do
    /// not become two entries; the newest spelling wins.
    func addToDictionary(word: String, heardAs: String = "") {
        let cleanWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHeard = heardAs.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanWord.isEmpty else { return }

        if let index = dictionary.firstIndex(where: { $0.word.caseInsensitiveCompare(cleanWord) == .orderedSame }) {
            var entry = dictionary[index]
            entry.word = cleanWord
            if !cleanHeard.isEmpty,
               cleanHeard.caseInsensitiveCompare(cleanWord) != .orderedSame,
               !entry.heardAs.contains(where: { $0.caseInsensitiveCompare(cleanHeard) == .orderedSame }) {
                entry.heardAs.append(cleanHeard)
            }
            dictionary[index] = entry
        } else {
            let heard = cleanHeard.isEmpty || cleanHeard.caseInsensitiveCompare(cleanWord) == .orderedSame
                ? [] : [cleanHeard]
            dictionary.append(DictionaryEntry(word: cleanWord, heardAs: heard))
            dictionary.sort { $0.word.localizedCaseInsensitiveCompare($1.word) == .orderedAscending }
        }
    }

    func removeFromDictionary(_ entry: DictionaryEntry) {
        dictionary.removeAll { $0.id == entry.id }
    }

    /// The instructions actually sent: the engine's prompt, plus one line
    /// naming the dictionary words so refining keeps their spelling. Used for
    /// both the request and the prewarm, so the warm session always matches.
    func effectivePrompt(for engine: CleanupEngine) -> String {
        let base = prompt(for: engine)
        guard let note = PersonalDictionary.promptNote(for: dictionary) else { return base }
        return base + "\n\n" + note
    }

    private func persistDictionary() {
        guard let data = try? JSONEncoder().encode(dictionary) else { return }
        defaults.set(data, forKey: Key.dictionary)
    }

    @Published var hasSeenWelcome: Bool {
        didSet { defaults.set(hasSeenWelcome, forKey: Key.hasSeenWelcome) }
    }

    // MARK: - Derived

    /// On device gets the compact prompt unless the user wrote their own. The
    /// full one is about four thousand characters, which would spend a quarter
    /// of that model's context window before any speech arrived.
    func prompt(for engine: CleanupEngine) -> String {
        switch engine {
        case .onDevice: return onDevicePrompt
        case .custom: return cleanupPrompt
        }
    }

    static func defaultPrompt(for engine: CleanupEngine) -> String {
        switch engine {
        case .onDevice: return DefaultPrompt.compact
        case .custom: return DefaultPrompt.cleanup
        }
    }

    func promptIsCustom(for engine: CleanupEngine) -> Bool {
        prompt(for: engine).trimmingCharacters(in: .whitespacesAndNewlines)
            != AppSettings.defaultPrompt(for: engine).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var customEndpointIsConfigured: Bool {
        !customBaseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !customModel.trimmingCharacters(in: .whitespaces).isEmpty
            && (!aiProvider.needsKey || !customKey.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// What is still missing, in a sentence, or nil when nothing is.
    var customEndpointProblem: String? {
        if customBaseURL.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Add the service's address."
        }
        if customModel.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Add a model name."
        }
        if aiProvider.needsKey && customKey.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Paste your \(aiProvider.serviceName) key."
        }
        return nil
    }

    /// Cleanup only runs when it is switched on and the chosen engine can
    /// actually run. Neither option needs a key from us, which is the point.
    var cleanupIsActive: Bool {
        guard cleanupEnabled else { return false }
        switch cleanupEngine {
        case .onDevice: return AppSettings.onDeviceCleanupAvailable
        case .custom: return customEndpointIsConfigured
        }
    }

    // MARK: - Init

    private init() {
        defaults.register(defaults: [
            Key.cleanupEnabled: true,
            Key.cleanupPrompt: DefaultPrompt.cleanup,
            Key.onDevicePrompt: DefaultPrompt.compact,
            Key.cleanupEngine: CleanupEngine.onDevice.rawValue,
            Key.customBaseURL: "",
            Key.customModel: "",
            Key.languageCode: "",
            Key.playSounds: true,
            Key.showRawInHistory: false,
            Key.hasSeenWelcome: false,
            Key.appearance: Appearance.system.rawValue,
            Key.micReadiness: MicReadiness.whileHolding.rawValue,
            Key.showLiveWords: true,
            Key.historyRetention: HistoryRetention.forever.rawValue
        ])

        cleanupEnabled = defaults.bool(forKey: Key.cleanupEnabled)

        // An untouched older default gets moved forward. Without this, anyone
        // who has already run the app keeps the prompt they first saw and never
        // gets an improvement to it, which is a silent way to ship nothing.
        let savedPrompt = defaults.string(forKey: Key.cleanupPrompt)
        if let savedPrompt, !DefaultPrompt.isRetired(savedPrompt) {
            cleanupPrompt = savedPrompt
        } else {
            cleanupPrompt = DefaultPrompt.cleanup
        }

        let savedOnDevice = defaults.string(forKey: Key.onDevicePrompt)
        if let savedOnDevice, !DefaultPrompt.isRetired(savedOnDevice) {
            onDevicePrompt = savedOnDevice
        } else {
            onDevicePrompt = DefaultPrompt.compact
        }

        cleanupEngine = CleanupEngine(rawValue: defaults.string(forKey: Key.cleanupEngine) ?? "") ?? .onDevice
        customBaseURL = defaults.string(forKey: Key.customBaseURL) ?? ""
        customModel = defaults.string(forKey: Key.customModel) ?? ""
        languageCode = defaults.string(forKey: Key.languageCode) ?? ""
        playSounds = defaults.bool(forKey: Key.playSounds)
        showRawInHistory = defaults.bool(forKey: Key.showRawInHistory)
        hasSeenWelcome = defaults.bool(forKey: Key.hasSeenWelcome)
        showLiveWords = defaults.bool(forKey: Key.showLiveWords)
        historyRetention = HistoryRetention(rawValue: defaults.string(forKey: Key.historyRetention) ?? "") ?? .forever

        // Someone who was already using Incant before the welcome existed
        // has nothing to set up, so they go straight to the tabs. Written
        // down at once, because hasSeenWelcome flips on the first launch and
        // would otherwise answer for a newcomer who quit halfway through.
        if defaults.object(forKey: Key.setupDone) != nil {
            setupDone = defaults.bool(forKey: Key.setupDone)
        } else {
            let alreadyUsing = defaults.bool(forKey: Key.hasSeenWelcome)
            setupDone = alreadyUsing
            defaults.set(alreadyUsing, forKey: Key.setupDone)
        }
        appearance = Appearance(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .system
        micReadiness = MicReadiness(rawValue: defaults.string(forKey: Key.micReadiness) ?? "") ?? .whileHolding

        if let data = defaults.data(forKey: Key.dictionary),
           let decoded = try? JSONDecoder().decode([DictionaryEntry].self, from: data) {
            dictionary = decoded
        } else {
            dictionary = []
        }

        var loadedBinding = HotkeyBinding.controlOption
        if let data = defaults.data(forKey: Key.hotkeyBinding),
           let decoded = try? JSONDecoder().decode(HotkeyBinding.self, from: data),
           decoded.isValid {
            loadedBinding = decoded
        }
        hotkeyBinding = loadedBinding

        // Which service. Settings saved before the presets existed are
        // matched by their address, and an empty one starts on Gemini.
        // Read from defaults rather than the properties: Swift allows no
        // reading of self until every stored property has a value.
        let provider: AIProvider
        if let saved = defaults.string(forKey: Key.aiProvider), let known = AIProvider(rawValue: saved) {
            provider = known
        } else {
            let savedURL = defaults.string(forKey: Key.customBaseURL) ?? ""
            let savedModel = defaults.string(forKey: Key.customModel) ?? ""
            provider = AIProvider.matching(baseURL: savedURL)
            defaults.set(provider.rawValue, forKey: Key.aiProvider)
            if savedURL.isEmpty && provider != .other {
                customBaseURL = provider.baseURL
                defaults.set(provider.baseURL, forKey: Key.customBaseURL)
                if savedModel.isEmpty {
                    customModel = provider.defaultModel
                    defaults.set(provider.defaultModel, forKey: Key.customModel)
                }
            }
            // The key used to live in one shared entry. Move it to the
            // entry for the service it was actually for.
            let legacy = KeychainStore.read(KeychainStore.Account.custom)
            if provider != .other, !legacy.isEmpty, KeychainStore.read(provider.keychainAccount).isEmpty {
                KeychainStore.write(legacy, account: provider.keychainAccount)
            }
        }
        aiProvider = provider
        customKey = KeychainStore.read(provider.keychainAccount)
    }

    // MARK: - Actions

    func restoreDefaultPrompt(for engine: CleanupEngine) {
        switch engine {
        case .onDevice: onDevicePrompt = DefaultPrompt.compact
        case .custom: cleanupPrompt = DefaultPrompt.cleanup
        }
    }

    /// Force any pending keychain write to happen right now.
    func flushKeys() {
        pendingKeySave?.cancel()
        pendingKeySave = nil
        persistKeys()
    }

    // MARK: - Persistence

    private func persistBinding() {
        guard let data = try? JSONEncoder().encode(hotkeyBinding) else { return }
        defaults.set(data, forKey: Key.hotkeyBinding)
    }

    private var pendingKeySave: DispatchWorkItem?

    private func scheduleKeySave() {
        pendingKeySave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.persistKeys()
        }
        pendingKeySave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    private func persistKeys() {
        KeychainStore.write(customKey, account: aiProvider.keychainAccount)
    }
}
