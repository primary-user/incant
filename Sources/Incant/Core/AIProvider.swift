import Foundation

/// The AI services Incant knows how to set up for you.
///
/// Every one of them speaks the same OpenAI style chat request, so one client
/// (CustomCleanup) talks to all of them. What a preset adds is the address,
/// a sensible model, where to get a key, and any tuning that service needs,
/// so choosing Gemini means pasting a key and nothing else.
enum AIProvider: String, CaseIterable, Identifiable {
    case gemini
    case openAI
    case groq
    case openRouter
    case deepSeek
    case ollama
    /// Any other OpenAI compatible endpoint, typed in by hand.
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gemini: return "Gemini"
        case .openAI: return "OpenAI"
        case .groq: return "Groq"
        case .openRouter: return "OpenRouter"
        case .deepSeek: return "DeepSeek"
        case .ollama: return "Ollama (on this Mac)"
        case .other: return "Other"
        }
    }

    /// The short name used in status lines and error messages.
    var serviceName: String {
        switch self {
        case .ollama: return "Ollama"
        case .other: return "Your AI service"
        default: return title
        }
    }

    /// Empty for Other, where the person types it.
    var baseURL: String {
        switch self {
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openAI: return "https://api.openai.com/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .ollama: return "http://localhost:11434/v1"
        case .other: return ""
        }
    }

    /// Filled in when the service is chosen. Only set where the name is
    /// known to be right; elsewhere the person picks their own model.
    var defaultModel: String {
        switch self {
        case .gemini: return AIProvider.geminiFast
        default: return ""
        }
    }

    /// Shown in the empty model field as an example.
    var modelPlaceholder: String {
        switch self {
        case .gemini: return AIProvider.geminiFast
        case .openAI: return "The model name from your OpenAI account"
        case .groq: return "A model name from the Groq console"
        case .openRouter: return "google/gemini-3.5-flash-lite"
        case .deepSeek: return "deepseek-chat"
        case .ollama: return "A model you have pulled, such as llama3.2"
        case .other: return "The name your service gives the model"
        }
    }

    /// Where to get a key, or nil when none is needed.
    var keyPage: URL? {
        switch self {
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .openAI: return URL(string: "https://platform.openai.com/api-keys")
        case .groq: return URL(string: "https://console.groq.com/keys")
        case .openRouter: return URL(string: "https://openrouter.ai/keys")
        case .deepSeek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .ollama, .other: return nil
        }
    }

    /// A local model runs without a key, and an endpoint of your own may too.
    var needsKey: Bool {
        switch self {
        case .ollama, .other: return false
        default: return true
        }
    }

    /// One line under the menu saying what this choice means.
    var detail: String {
        switch self {
        case .gemini:
            return "Google's Gemini. Fast and good with how people actually talk. Google AI Studio gives free keys with a daily limit."
        case .openAI:
            return "OpenAI's models, with a key from your OpenAI account. Paid per use."
        case .groq:
            return "Very fast open models, with a key from Groq."
        case .openRouter:
            return "One key for models from many companies."
        case .deepSeek:
            return "DeepSeek's models, with a key from DeepSeek. Paid per use."
        case .ollama:
            return "A model running on this Mac through Ollama. Nothing leaves your Mac, and no key is needed."
        case .other:
            return "Any service that accepts OpenAI style chat requests."
        }
    }

    /// Extra request fields this service wants.
    ///
    /// Gemini 3 models think before they answer and cannot be told not to.
    /// Thinking at the lowest level is what keeps a refine near half a
    /// second instead of several, and proofreading needs no deliberation.
    var extraRequestFields: [String: String] {
        switch self {
        case .gemini: return ["reasoning_effort": "minimal"]
        default: return [:]
        }
    }

    /// The keychain entry for this service's key, so switching services does
    /// not hand one company's key to another. Other keeps the entry the app
    /// has always used.
    var keychainAccount: String {
        switch self {
        case .other: return KeychainStore.Account.custom
        default: return KeychainStore.Account.custom + "." + rawValue
        }
    }

    // MARK: - Gemini models

    static let geminiFast = "gemini-3.5-flash-lite"
    static let geminiSmart = "gemini-3.5-flash"

    /// The two Gemini models offered in a menu, fastest first.
    static let geminiModels: [(id: String, title: String)] = [
        (geminiFast, "Flash-Lite, fastest"),
        (geminiSmart, "Flash, smarter, slower")
    ]

    /// Works out which preset an address belongs to, for settings saved
    /// before presets existed.
    static func matching(baseURL: String) -> AIProvider {
        let address = baseURL.lowercased()
        if address.isEmpty { return .gemini }
        if address.contains("generativelanguage.googleapis.com") { return .gemini }
        if address.contains("api.openai.com") { return .openAI }
        if address.contains("api.groq.com") { return .groq }
        if address.contains("openrouter.ai") { return .openRouter }
        if address.contains("api.deepseek.com") { return .deepSeek }
        if address.contains("localhost:11434") || address.contains("127.0.0.1:11434") { return .ollama }
        return .other
    }
}
