import Foundation

/// Asks GitHub whether a newer release of Incant exists.
///
/// This is the one place the app itself reaches the internet without an AI
/// service being set up, so it only ever runs when someone clicks Check for
/// updates. Nothing about the person or their Mac is sent: it is a plain read
/// of a public page.
enum UpdateChecker {

    /// Where Incant lives. Releases are read from here and the Download
    /// button opens here.
    static let repository = "primary-user/incant"

    static var releasesPage: URL? {
        URL(string: "https://github.com/\(repository)/releases")
    }

    enum Outcome: Equatable {
        case upToDate(String)
        case available(version: String, page: URL)
        /// The project has not published a release yet.
        case noReleases
        case failed(String)
    }

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    static func check() async -> Outcome {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            return .failed("The update address could not be read.")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // GitHub turns away requests with no user agent at all.
        request.setValue("Incant", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await HTTP.session.data(for: request)
        } catch {
            return .failed("Could not reach GitHub. \(error.localizedDescription)")
        }

        guard let http = response as? HTTPURLResponse else {
            return .failed("GitHub sent a reply Incant could not read.")
        }
        // GitHub answers "latest release" with 404 when there are none.
        if http.statusCode == 404 { return .noReleases }
        guard (200..<300).contains(http.statusCode) else {
            return .failed("GitHub answered with error \(http.statusCode). Try again later.")
        }

        struct Release: Decodable {
            let tag_name: String
            let html_url: String?
        }

        guard let release = try? JSONDecoder().decode(Release.self, from: data) else {
            return .failed("GitHub sent a reply Incant could not read.")
        }

        let latest = normalized(release.tag_name)
        let current = currentVersion
        guard isNewer(latest, than: current) else { return .upToDate(current) }

        let page = release.html_url.flatMap { URL(string: $0) } ?? releasesPage
        guard let page else { return .failed("The release page address could not be read.") }
        return .available(version: latest, page: page)
    }

    /// "v1.2.0" and "1.2.0" are the same version.
    static func normalized(_ tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// Compares dotted versions number by number, so 1.10 is newer than 1.9
    /// and 1.2 equals 1.2.0.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let left = numbers(in: candidate)
        let right = numbers(in: current)
        var index = 0
        while index < max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a > b }
            index += 1
        }
        return false
    }

    private static func numbers(in version: String) -> [Int] {
        version.split(separator: ".").map { part in
            Int(part.prefix(while: { $0.isNumber })) ?? 0
        }
    }
}
