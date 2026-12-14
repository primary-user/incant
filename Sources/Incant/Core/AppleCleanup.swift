import Foundation
import FoundationModels

/// Cleanup through Apple's on device language model.
///
/// No key, no account, no network, no bill. The model ships with the OS, so a
/// first run needs nothing configured at all.
///
/// Two things make it different from a custom endpoint. Its context window is
/// small, so text is split harder and given the compact prompt. And Apple runs
/// its own safety guardrail, which can refuse a transcript outright. Cleanup
/// has always degraded to pasting the raw text, so a refusal costs the tidy up
/// rather than the dictation.
enum AppleCleanup {

    enum CleanupError: LocalizedError {
        case notEligible
        case intelligenceOff
        case modelNotReady
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .notEligible:
                return "This Mac cannot run Apple's on device model."
            case .intelligenceOff:
                return "Apple Intelligence is switched off. Turn it on in System Settings so Incant can refine on device."
            case .modelNotReady:
                return "Apple's on device model is still downloading. Try again shortly."
            case .refused(let detail):
                return "Apple's model would not refine this text. \(detail)"
            }
        }
    }

    /// Smaller than the custom endpoint chunks. The window has to hold the prompt, the
    /// chunk, and the rewritten chunk all at once.
    static let chunkLimit = 1200
    static let chunkTarget = 1000
    static let maxConcurrentChunks = 2

    /// Why on device cleanup cannot run right now, or nil when it can.
    static func unavailableReason() -> CleanupError? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .notEligible
            case .appleIntelligenceNotEnabled: return .intelligenceOff
            case .modelNotReady: return .modelNotReady
            @unknown default: return .modelNotReady
            }
        @unknown default:
            return .modelNotReady
        }
    }

    static var isReady: Bool { unavailableReason() == nil }

    /// Apple's model with the guardrail meant for rewriting text someone
    /// already wrote. The default guardrail judges the dictation as though it
    /// were a request, so a sentence with a swear word or a blunt opinion in
    /// it could be refused outright and pasted unrefined. Proofreading your
    /// own words is a content transformation, which is what this mode is for.
    private static let model = SystemLanguageModel(
        useCase: .general,
        guardrails: .permissiveContentTransformations
    )

    // MARK: - Cleaning

    static func clean(text: String, systemPrompt: String) async throws -> String {
        if let blocked = unavailableReason() { throw blocked }

        let chunks = TextChunker.split(text, limit: chunkLimit, target: chunkTarget)
        if chunks.count > 1 {
            DebugLog.write("apple cleanup: \(text.count) chars split into \(chunks.count) chunks")
            return try await cleanInParallel(chunks: chunks, systemPrompt: systemPrompt)
        }
        return try await cleanOne(text, systemPrompt: systemPrompt)
    }

    // MARK: - Warming up

    /// The opening of every request, up to where the dictation itself starts.
    /// Shared by prewarm and cleanOne so the cached prefix always matches.
    private static let framePrefix = """
    Proofread this dictation. Return only the corrected text.

    \(CleanupGate.openTag)

    """

    private static let warmLock = NSLock()
    private static var warmSession: LanguageModelSession?
    private static var warmPrompt: String?

    /// Called on key down. Builds a fresh session and asks the model to load
    /// the instructions and the request prefix while you are still talking,
    /// so the first chunk does not pay for that after you let go. A session
    /// that goes unused is simply replaced on the next take.
    static func prewarm(systemPrompt: String) {
        guard isReady else { return }
        let session = LanguageModelSession(model: model, instructions: systemPrompt)
        session.prewarm(promptPrefix: Prompt(framePrefix))

        warmLock.lock()
        warmSession = session
        warmPrompt = systemPrompt
        warmLock.unlock()
    }

    /// Hands over the warm session once, and only if it was built with the
    /// same instructions. Everything else gets a new session.
    private static func takeWarmSession(for systemPrompt: String) -> LanguageModelSession? {
        warmLock.lock()
        defer { warmLock.unlock() }
        let session = warmPrompt == systemPrompt ? warmSession : nil
        warmSession = nil
        warmPrompt = nil
        return session
    }

    // MARK: - One request

    private static func cleanOne(_ text: String, systemPrompt: String) async throws -> String {
        // A fresh session per chunk on purpose. Sessions accumulate a
        // transcript, and carrying one take's words into the next chunk would
        // both waste the window and risk bleeding text between them. The warm
        // session is fresh too, it has only been loaded, never used.
        let warm = takeWarmSession(for: systemPrompt)
        let session = warm ?? LanguageModelSession(model: model, instructions: systemPrompt)
        // In the log so a slow refine can be told apart: a model that was
        // warmed during the hold, or one that had to load after it.
        DebugLog.write("apple cleanup: \(text.count) chars, warm session \(warm == nil ? "missed" : "used")")

        // Greedy, so the same words always come back the same way. A
        // proofreader has no business being creative.
        let options = GenerationOptions(
            samplingMode: .greedy,
            maximumResponseTokens: max(256, min(2048, text.count))
        )

        // Framed, so the model can tell the text it is editing apart from a
        // message addressed to it. A bare "Hello, does this work?" reads like
        // a question to the model, and it tried to avoid answering it by
        // reaching for the only safe looking text it had.
        let framed = framePrefix + text + "\n" + CleanupGate.closeTag

        do {
            let response = try await session.respond(to: framed, options: options)
            return CleanupGate.sanitize(response.content, raw: text)
        } catch {
            // Deliberately not matching on specific error cases. The enum is
            // already deprecated in the next OS in favour of a different one,
            // and the message is what the user sees either way.
            throw CleanupError.refused(error.localizedDescription)
        }
    }

    private static func cleanInParallel(chunks: [String], systemPrompt: String) async throws -> String {
        var results = [String](repeating: "", count: chunks.count)

        try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var next = 0
            var running = 0

            func add(_ index: Int) {
                let piece = chunks[index]
                group.addTask {
                    let cleaned = try await cleanOne(piece, systemPrompt: systemPrompt)
                    return (index, cleaned)
                }
            }

            while next < chunks.count && running < maxConcurrentChunks {
                add(next)
                next += 1
                running += 1
            }

            while running > 0 {
                guard let (index, cleaned) = try await group.next() else { break }
                results[index] = cleaned
                running -= 1

                if next < chunks.count {
                    add(next)
                    next += 1
                    running += 1
                }
            }
        }

        return results.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
