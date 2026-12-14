import Foundation

/// Cleanup through any OpenAI compatible chat endpoint.
///
/// One client instead of one per vendor. Nearly everything speaks this shape,
/// so a single base URL, key and model name covers OpenAI, DeepSeek, Groq,
/// OpenRouter, Gemini's compatibility endpoint, and a local Ollama. People
/// point it at whatever they already pay for rather than signing up for
/// something new.
///
/// A local endpoint is the interesting case: http://localhost:11434/v1 with
/// Ollama keeps the whole app offline while still using a model far larger
/// than the one built into macOS.
enum CustomCleanup {

    private static let name = "Your AI service"

    /// Roomier than the on device limits, because a hosted model has a far
    /// bigger window. Still chunked, so one very long take cannot blow past
    /// whatever the endpoint on the other end happens to allow.
    static let chunkLimit = 1500
    static let chunkTarget = 1200
    static let maxConcurrentChunks = 3

    static func clean(
        text: String,
        baseURL: String,
        apiKey: String,
        model: String,
        systemPrompt: String
    ) async throws -> String {

        let chunks = TextChunker.split(text, limit: chunkLimit, target: chunkTarget)
        guard chunks.count > 1 else {
            return try await cleanOne(
                text: text, baseURL: baseURL, apiKey: apiKey,
                model: model, systemPrompt: systemPrompt
            )
        }

        DebugLog.write("custom cleanup: \(text.count) chars split into \(chunks.count) chunks")

        var results = [String](repeating: "", count: chunks.count)
        try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var next = 0
            var running = 0

            func add(_ index: Int) {
                let piece = chunks[index]
                group.addTask {
                    let cleaned = try await cleanOne(
                        text: piece, baseURL: baseURL, apiKey: apiKey,
                        model: model, systemPrompt: systemPrompt
                    )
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

    // MARK: - Request shape

    private static let shapeLock = NSLock()
    private static var modernModels = Set<String>()

    private static func prefersModernShape(_ model: String) -> Bool {
        shapeLock.lock()
        defer { shapeLock.unlock() }
        return modernModels.contains(model)
    }

    private static func rememberModernShape(_ model: String) {
        shapeLock.lock()
        modernModels.insert(model)
        shapeLock.unlock()
    }

    // MARK: - Testing the setup

    /// Sends one tiny request, for the Test button in Settings. Returns nil
    /// when the service answered, or a sentence saying what went wrong.
    static func test(baseURL: String, apiKey: String, model: String) async -> String? {
        do {
            _ = try await cleanOne(
                text: "Hello there, this is a test.",
                baseURL: baseURL,
                apiKey: apiKey,
                model: model,
                systemPrompt: "Return the user's text exactly as written."
            )
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Accepts a base URL with or without a trailing slash, and with or
    /// without /v1, because people paste all of those.
    static func endpoint(from base: String) -> URL? {
        var trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        while trimmed.hasSuffix("/") { trimmed.removeLast() }

        if trimmed.hasSuffix("/chat/completions") {
            return URL(string: trimmed)
        }
        return URL(string: trimmed + "/chat/completions")
    }

    private static func cleanOne(
        text: String,
        baseURL: String,
        apiKey: String,
        model: String,
        systemPrompt: String
    ) async throws -> String {

        guard let url = endpoint(from: baseURL) else {
            throw ServiceError.transport(service: name, detail: "That base URL could not be read.")
        }

        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            throw ServiceError.transport(service: name, detail: "No model name set.")
        }

        // A local model usually wants no key at all, so an empty one is not an
        // error here the way it is for a hosted service.
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let budget = max(512, min(16384, text.count / 2))

        func send(modern: Bool) async throws -> (status: Int, data: Data) {
            var body: [String: Any] = [
                "model": trimmedModel,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": text]
                ]
            ]
            if modern {
                // Newer OpenAI models take the limit under a different name
                // and refuse any temperature but their own.
                body["max_completion_tokens"] = max(budget, 2048)
            } else {
                body["temperature"] = 0
                body["max_tokens"] = budget
            }

            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !key.isEmpty {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
            guard let payload = try? JSONSerialization.data(withJSONObject: body) else {
                throw ServiceError.invalidResponse(service: name)
            }
            request.httpBody = payload

            do {
                let (data, response) = try await HTTP.session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ServiceError.invalidResponse(service: name)
                }
                return (http.statusCode, data)
            } catch let error as ServiceError {
                throw error
            } catch {
                throw ServiceError.transport(service: name, detail: error.localizedDescription)
            }
        }

        // Most services take the classic request. One that rejects it over
        // max_tokens or temperature gets the newer shape, and the model is
        // remembered so later takes skip the wasted first try.
        let modern = prefersModernShape(trimmedModel)
        var reply = try await send(modern: modern)
        if !modern, reply.status == 400 {
            let complaint = HTTP.detail(from: reply.data).lowercased()
            if complaint.contains("max_tokens")
                || complaint.contains("max_completion_tokens")
                || complaint.contains("temperature") {
                DebugLog.write("custom cleanup: \(trimmedModel) wants the newer request shape, retrying")
                rememberModernShape(trimmedModel)
                reply = try await send(modern: true)
            }
        }

        let data = reply.data
        guard (200..<300).contains(reply.status) else {
            throw ServiceError.http(
                status: reply.status,
                service: name,
                detail: HTTP.detail(from: data)
            )
        }

struct Reply: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message?
            }
            let choices: [Choice]?
        }

        guard let decoded = try? JSONDecoder().decode(Reply.self, from: data),
              let content = decoded.choices?.first?.message?.content
        else {
            throw ServiceError.invalidResponse(service: name)
        }

        let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw ServiceError.emptyResult(service: name) }
        return cleaned
    }
}
