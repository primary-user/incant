import Foundation
import Combine

/// One completed dictation.
struct DictationEntry: Codable, Identifiable, Equatable {
    var id: UUID
    var date: Date
    /// What the transcriber heard, with dictionary spellings applied, before
    /// any refining. Shown as Original in History.
    var rawText: String
    /// What was actually pasted. Equals `rawText` when cleanup was off or failed.
    var finalText: String
    var cleanupApplied: Bool
    var audioSeconds: Double
    var transcribeMs: Int
    var cleanupMs: Int
    /// The app that had focus when you started talking.
    var targetApp: String

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        rawText: String,
        finalText: String,
        cleanupApplied: Bool,
        audioSeconds: Double,
        transcribeMs: Int,
        cleanupMs: Int,
        targetApp: String
    ) {
        self.id = id
        self.date = date
        self.rawText = rawText
        self.finalText = finalText
        self.cleanupApplied = cleanupApplied
        self.audioSeconds = audioSeconds
        self.transcribeMs = transcribeMs
        self.cleanupMs = cleanupMs
        self.targetApp = targetApp
    }

    var wordCount: Int {
        finalText.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).count
    }

    /// True when the cleanup pass actually changed something.
    var cleanupChangedText: Bool { cleanupApplied && rawText != finalText }
}

/// The running totals on the Dictate tab. Numbers only, never words. They are
/// kept apart from the entries so that a history limit, or no history at all,
/// does not wind them back.
struct UsageStats: Codable, Equatable {
    var takes = 0
    var words = 0
    var savedSeconds: Double = 0
    /// The start of the day the latest take belongs to, as seconds since the
    /// reference date. Lets "Today" reset itself without storing any dates
    /// of individual dictations.
    var dayStart: Double = 0
    var dayTakes = 0

    /// How much longer the same words would have taken to type at a steady
    /// 40 words a minute, less the time spent saying them.
    static func saved(by entry: DictationEntry) -> Double {
        max(0, Double(entry.wordCount) / 40.0 * 60.0 - entry.audioSeconds)
    }
}

/// The log of dictations, kept as JSON in Application Support, and the usage
/// totals, kept in the app's preferences.
///
/// How long entries are kept is the person's choice, from Settings. The file
/// is plain text on their own disk, so "for ever" should not be the only
/// answer on offer.
final class HistoryStore: ObservableObject {

    static let shared = HistoryStore()

    private static let maxEntries = 1000
    private static let statsKey = "usageStats"

    @Published private(set) var entries: [DictationEntry] = []
    @Published private(set) var stats = UsageStats()

    private let queue = DispatchQueue(label: "com.artchemylabs.incant.history", qos: .utility)
    private let fileURL: URL
    private var retention: AppSettings.HistoryRetention

    private init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory

        let folder = base.appendingPathComponent("Incant", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        fileURL = folder.appendingPathComponent("history.json")
        retention = AppSettings.shared.historyRetention

        let loaded = HistoryStore.load(from: fileURL)

        // The totals are new. Anyone who was already using Incant gets them
        // counted up once from the history they have, so the tiles do not
        // start again from zero.
        if let data = UserDefaults.standard.data(forKey: HistoryStore.statsKey),
           let saved = try? JSONDecoder().decode(UsageStats.self, from: data) {
            stats = saved
        } else {
            stats = HistoryStore.totals(from: loaded)
            persistStats()
        }

        entries = loaded
        if prune() { persist() }
    }

    var storageLocation: URL { fileURL }

    /// Dictations so far today. Zero as soon as the day changes.
    var todayTakes: Int {
        stats.dayStart == HistoryStore.startOfToday() ? stats.dayTakes : 0
    }

    // MARK: - Mutations

    /// Counts a finished dictation, and keeps it unless history is off.
    func record(_ entry: DictationEntry) {
        var next = stats
        let today = HistoryStore.startOfToday()
        if next.dayStart != today {
            next.dayStart = today
            next.dayTakes = 0
        }
        next.dayTakes += 1
        next.takes += 1
        next.words += entry.wordCount
        next.savedSeconds += UsageStats.saved(by: entry)
        stats = next
        persistStats()

        guard retention != .off else { return }

        entries.insert(entry, at: 0)
        if entries.count > HistoryStore.maxEntries {
            entries.removeLast(entries.count - HistoryStore.maxEntries)
        }
        prune()
        persist()
    }

    func delete(_ entry: DictationEntry) {
        entries.removeAll { $0.id == entry.id }
        persist()
    }

    func clearAll() {
        entries.removeAll()
        persist()
    }

    // MARK: - Retention

    /// Called when the setting changes. Anything the new limit no longer
    /// allows is erased at once, which is what choosing a limit means.
    func applyRetention(_ next: AppSettings.HistoryRetention) {
        retention = next
        if prune() { persist() }
    }

    /// How many saved dictations a limit would erase, so Settings can ask
    /// before it happens.
    func countErased(by option: AppSettings.HistoryRetention) -> Int {
        guard let cutoff = HistoryStore.cutoff(for: option) else { return 0 }
        return entries.filter { $0.date < cutoff }.count
    }

    /// Drops whatever is older than the limit. True when anything went.
    @discardableResult
    private func prune() -> Bool {
        guard let cutoff = HistoryStore.cutoff(for: retention) else { return false }
        let before = entries.count
        entries.removeAll { $0.date < cutoff }
        return entries.count != before
    }

    /// The oldest date a limit keeps, or nil when it keeps everything.
    /// "Off" keeps nothing, so its cutoff is the far future.
    private static func cutoff(for option: AppSettings.HistoryRetention) -> Date? {
        switch option {
        case .forever: return nil
        case .off: return Date.distantFuture
        default:
            guard let days = option.days else { return nil }
            return Date().addingTimeInterval(-Double(days) * 86_400)
        }
    }

    // MARK: - Totals

    private static func startOfToday() -> Double {
        Calendar.current.startOfDay(for: Date()).timeIntervalSinceReferenceDate
    }

    private static func totals(from entries: [DictationEntry]) -> UsageStats {
        var totals = UsageStats()
        let calendar = Calendar.current
        totals.takes = entries.count
        totals.words = entries.reduce(0) { $0 + $1.wordCount }
        totals.savedSeconds = entries.reduce(0) { $0 + UsageStats.saved(by: $1) }
        totals.dayStart = startOfToday()
        totals.dayTakes = entries.filter { calendar.isDateInToday($0.date) }.count
        return totals
    }

    private func persistStats() {
        guard let data = try? JSONEncoder().encode(stats) else { return }
        UserDefaults.standard.set(data, forKey: HistoryStore.statsKey)
    }

    // MARK: - Disk

    private func persist() {
        let snapshot = entries
        let url = fileURL
        queue.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func load(from url: URL) -> [DictationEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([DictationEntry].self, from: data)) ?? []
    }
}
