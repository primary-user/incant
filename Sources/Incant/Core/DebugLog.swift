import Foundation

/// Append only log written next to the project, so a build can be watched from
/// outside the app while a problem is being chased down.
///
/// build.sh stamps the project folder into Info.plist as IncantLogDirectory.
/// If that key is missing the log falls back to Application Support.
enum DebugLog {

    static let fileName = "incant-debug.log"

    private static let queue = DispatchQueue(label: "com.artchemylabs.incant.debuglog")
    private static let started = Date()

    private static let url: URL? = {
        let fileManager = FileManager.default

        if let directory = Bundle.main.object(forInfoDictionaryKey: "IncantLogDirectory") as? String,
           !directory.isEmpty {
            let folder = URL(fileURLWithPath: directory, isDirectory: true)
            if fileManager.fileExists(atPath: folder.path) {
                return folder.appendingPathComponent(fileName)
            }
        }

        guard let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let folder = base.appendingPathComponent("Incant", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(fileName)
    }()

    static var path: String { url?.path ?? "unavailable" }

    /// Per keystroke chatter. Off by default; the log is for launch order,
    /// pipeline timings and failures, which stay small.
    static var verbose = false

    static func trace(_ message: @autoclosure () -> String) {
        guard verbose else { return }
        write(message())
    }

    /// Truncates the file, so each launch starts clean.
    static func begin(_ note: String) {
        guard let url else { return }
        queue.async {
            let header = "=== \(note) — \(ISO8601DateFormatter().string(from: Date()))\n"
            try? Data(header.utf8).write(to: url, options: .atomic)
        }
    }

    static func write(_ message: String) {
        guard let url else { return }
        let stamp = String(format: "%8.3f", Date().timeIntervalSince(started))
        let thread = Thread.isMainThread ? "main" : "bg  "
        let line = "[\(stamp)] [\(thread)] \(message)\n"

        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
