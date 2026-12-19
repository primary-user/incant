import Foundation

// MARK: - Errors

enum ServiceError: LocalizedError {
    case missingAPIKey(service: String)
    case http(status: Int, service: String, detail: String)
    case invalidResponse(service: String)
    case emptyResult(service: String)
    case transport(service: String, detail: String)
    /// The call was fine, it just did not finish inside its budget. This is a
    /// different thing from being unable to reach the service, and saying so
    /// matters when someone is trying to work out what went wrong.
    case timedOut(service: String, seconds: Double)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let service):
            return "No \(service) API key. Add one in Incant under Settings."
        case .http(let status, let service, let detail):
            let hint: String
            switch status {
            case 401, 403:
                // Some services answer an exhausted quota with 401, so the
                // status code alone is not enough to say what happened.
                // Reporting a rejected key when an allowance simply ran out
                // sends someone hunting for a problem that is not there.
                let body = detail.lowercased()
                if body.contains("quota") || body.contains("credit") || body.contains("exceed") {
                    hint = "Out of credits. The key is fine, the allowance ran out."
                } else {
                    hint = "The API key was rejected."
                }
            case 400 where HTTP.looksLikeBadKey(detail):
                // Gemini answers a bad key with 400, not 401.
                hint = "The API key was rejected."
            case 404: hint = "The model name looks wrong."
            case 429: hint = "Rate limited or out of credits."
            case 500...599: hint = "\(service) is having trouble."
            default: hint = "Request rejected."
            }
            return "\(service) \(status). \(hint) \(detail)".trimmingCharacters(in: .whitespaces)
        case .invalidResponse(let service):
            return "\(service) sent a response Incant could not read."
        case .emptyResult(let service):
            return "\(service) returned nothing."
        case .transport(let service, let detail):
            return "Could not reach \(service). \(detail)"
        case .timedOut(let service, let seconds):
            return String(format: "%@ did not answer within %.0f seconds, so your original words were pasted.", service, seconds)
        }
    }

    /// One short line, for the floating indicator.
    var shortMessage: String {
        switch self {
        case .missingAPIKey(let service): return "\(service) key missing"
        case .http(let status, let service, let detail):
            let body = detail.lowercased()
            if (status == 401 || status == 403 || status == 429),
               body.contains("quota") || body.contains("credit") || body.contains("exceed") {
                return "\(service) out of credits"
            }
            if HTTP.looksLikeBadKey(detail) { return "\(service) key rejected" }
            return "\(service) error \(status)"
        case .invalidResponse(let service): return "\(service) gave a bad reply"
        case .emptyResult(let service): return "\(service) heard nothing"
        case .transport: return "Network error"
        case .timedOut: return "Refining took too long"
        }
    }
}

// MARK: - Session

enum HTTP {
    /// One shared session so TLS handshakes get reused between dictations.
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 90
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 4
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// True when an error body says the key is wrong, whatever status came
    /// with it.
    static func looksLikeBadKey(_ detail: String) -> Bool {
        let body = detail.lowercased()
        return body.contains("api key not valid")
            || body.contains("api_key_invalid")
            || body.contains("invalid api key")
            || body.contains("incorrect api key")
    }

    /// Trim a response body down to something readable in an error message.
    static func detail(from data: Data) -> String {
        guard let text = String(data: data, encoding: .utf8) else { return "" }
        let flat = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if flat.count <= 240 { return flat }
        return String(flat.prefix(240)) + "..."
    }
}
