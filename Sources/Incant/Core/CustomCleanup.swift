import Foundation

/// Cleanup through any OpenAI compatible chat endpoint. AIProvider holds the
/// presets, Gemini among them, that fill the endpoint in for you.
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

    /// Everything needed to reach one service, gathered on the main thread.
    struct Endpoint {
        var baseURL: String
        var apiKey: String
        var model: String
        /// "Gemini", "OpenAI" and so on, for messages and the log.
        var serviceName: String
        /// Fields a particular service wants added to every request.
        var extraFields: [String: String] = [:]
    }

    /// Roomier than the on device limits, because a hosted model has a far
    /// bigger window. Still chunked, so one very long take cannot blow past
    /// whatever the endpoint on the other end happens to allow.
    static let chunkLimit = 1500
    static let chunkTarget = 1200
    static let maxConcurrentChunks = 3

    static func clean(
        text: String,
        endpoint: Endpoint,
        systemPrompt: String
    ) async throws -> String {

        let chunks = TextChunker.split(text, limit: chunkLimit, target: chunkTarget)
        guard chunks.count > 1 else {
            return try await cleanOne(text: text, endpoint: endpoint, systemPrompt: systemPrompt)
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
                        text: piece, endpoint: endpoint, systemPrompt: systemPrompt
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
    /// Models that turned down one of the extra fields, so it is no longer
    /// sent to them.
    private static var plainModels = Set<String>()

    private static func prefersPlainRequest(_ model: String) -> Bool {
        shapeLock.lock()
        defer { shapeLock.unlock() }
        return plainModels.contains(model)
    }

    private static func rememberPlainRequest(_ model: String) {
        shapeLock.lock()
        plainModels.insert(model)
        shapeLock.unlock()
    }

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
    static func test(endpoint: Endpoint) async -> String? {
        do {
            _ = try await cleanOne(
                text: "Hello there, this is a test.",
                endpoint: endpoint,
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
        endpoint service: Endpoint,
        systemPrompt: String
    ) async throws -> String {

        let name = service.serviceName
        guard !service.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ServiceError.transport(service: name, detail: "No service address set.")
        }
        guard let url = endpoint(from: service.baseURL) else {
            throw ServiceError.transport(service: name, detail: "That base URL could not be read.")
        }

        let trimmedModel = service.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            throw ServiceError.transport(service: name, detail: "No model name set.")
        }

        // A local model usually wants no key at all, so an empty one is not an
        // error here the way it is for a hosted service.
        let key = service.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // Roomy, because a model that thinks spends some of this before it
        // writes a word, and a reply cut short is thrown away.
        let budget = max(1024, min(16384, text.count / 2))

        func send(modern: Bool, plain: Bool) async throws -> (status: Int, data: Data) {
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
            if !plain {
                for (field, value) in service.extraFields { body[field] = value }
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
        var modern = prefersModernShape(trimmedModel)
        var plain = service.extraFields.isEmpty || prefersPlainRequest(trimmedModel)
        var reply = try await send(modern: modern, plain: plain)

        // A model that rejects one of the extra fields, such as a Gemini
        // model that does not take reasoning_effort, is asked again without
        // them, and remembered.
        if !plain, reply.status == 400 {
            let complaint = HTTP.detail(from: reply.data).lowercased()
            let rejectedExtra = service.extraFields.keys.contains { complaint.contains($0.lowercased()) }
                || complaint.contains("reasoning") || complaint.contains("thinking")
            if rejectedExtra {
                DebugLog.write("custom cleanup: \(trimmedModel) turned down the extra fields, retrying without them")
                rememberPlainRequest(trimmedModel)
                plain = true
                reply = try await send(modern: modern, plain: plain)
            }
        }

        if !modern, reply.status == 400 {
            let complaint = HTTP.detail(from: reply.data).lowercased()
            if complaint.contains("max_tokens")
                || complaint.contains("max_completion_tokens")
                || complaint.contains("temperature") {
                DebugLog.write("custom cleanup: \(trimmedModel) wants the newer request shape, retrying")
                rememberModernShape(trimmedModel)
                modern = true
                reply = try await send(modern: modern, plain: plain)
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
