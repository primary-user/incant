import SwiftUI
import AppKit

struct HistoryView: View {

    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var settings = AppSettings.shared

    @State private var query = ""
    @State private var confirmingClear = false
    @State private var teaching: DictationEntry?

    var body: some View {
        let entries = filtered

        VStack(alignment: .leading, spacing: 0) {
            toolbar(matches: entries.count)
                .pageColumn()
                .padding(.bottom, Space.md)

            if entries.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xs) {
                        // Grouped by day. The date is said once per day
                        // instead of on every row, and each row keeps only
                        // its time.
                        ForEach(HistoryView.days(of: entries)) { day in
                            Text(day.title)
                                .font(.incantCaptionStrong)
                                .foregroundColor(Theme.textTertiary)
                                .padding(.top, Space.xs)
                                .padding(.leading, Space.xxs)
                                .accessibilityAddTraits(.isHeader)

                            ForEach(day.entries) { entry in
                                HistoryRow(
                                    entry: entry,
                                    showOriginal: settings.showRawInHistory,
                                    onTeach: { teaching = entry },
                                    onDelete: { history.delete(entry) }
                                )
                            }
                        }
                    }
                    .pageColumn()
                    .padding(.bottom, Space.lg)
                }
            }
        }
        .sheet(item: $teaching) { entry in
            TeachWordSheet(entry: entry) { teaching = nil }
        }
    }

    // MARK: - Toolbar

    private func toolbar(matches: Int) -> some View {
        HStack(spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.incantCallout)
                    .foregroundColor(Theme.textTertiary)
                TextField("Search history", text: $query)
                    .textFieldStyle(.plain)
                    .font(.incantBody)
                    .foregroundColor(Theme.text)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.incantCallout)
                            .foregroundColor(Theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear the search")
                    .accessibilityLabel("Clear the search")
                }
            }
            .padding(.horizontal, Space.sm)
            .frame(minHeight: Theme.controlHeight)
            .frame(maxWidth: 260)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous).fill(Theme.field)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )

            // Two named states instead of one switch, so both choices are
            // visible and nobody has to guess what "off" shows.
            Picker("Show", selection: $settings.showRawInHistory) {
                Text("Refined").tag(false)
                Text("Original").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Original shows exactly what you said, before Incant refined it.")

            Spacer(minLength: 0)

            // Only worth a word while searching. "19 of 19" said nothing.
            if !query.isEmpty {
                Text(matches == 1 ? "1 match" : "\(matches) matches")
                    .font(.incantCallout)
                    .foregroundColor(Theme.textTertiary)
            }

            if confirmingClear {
                Button("Clear all history?") {
                    history.clearAll()
                    confirmingClear = false
                }
                .buttonStyle(GhostButtonStyle(destructive: true))

                Button("Cancel") { confirmingClear = false }
                    .buttonStyle(GhostButtonStyle())
            } else {
                Button("Clear all") { confirmingClear = true }
                    .buttonStyle(GhostButtonStyle())
                    .disabled(history.entries.isEmpty)
            }
        }
    }

    // MARK: - Empty

    private var emptyState: some View {
        VStack(spacing: Space.xs) {
            Image(systemName: history.entries.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundColor(Theme.textTertiary)
                .padding(.bottom, Space.xxs)
            Text(emptyTitle)
                .font(.incantHeadline)
                .foregroundColor(Theme.textSecondary)
            Text(emptyDetail)
                .font(.incantCallout)
                .foregroundColor(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, Space.xl * 2)
    }

    private var historyIsOff: Bool {
        settings.historyRetention == .off && history.entries.isEmpty
    }

    private var emptyTitle: String {
        if historyIsOff { return "History is off" }
        return history.entries.isEmpty ? "Nothing here yet" : "No matches"
    }

    private var emptyDetail: String {
        if historyIsOff {
            return "Incant is not saving what you dictate. You can change that in Settings, under Your data."
        }
        return history.entries.isEmpty
            ? "Hold \(settings.hotkeyBinding.label) anywhere and start talking."
            : "Try a different word, or clear the search."
    }

    // MARK: - Days

    struct Day: Identifiable {
        let id: Date
        let title: String
        let entries: [DictationEntry]
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter
    }()

    /// Splits a newest first list into runs that share a calendar day.
    static func days(of entries: [DictationEntry]) -> [Day] {
        let calendar = Calendar.current
        var days: [Day] = []
        var currentStart: Date?
        var bucket: [DictationEntry] = []

        func close() {
            guard let start = currentStart, !bucket.isEmpty else { return }
            let title: String
            if calendar.isDateInToday(start) {
                title = "Today"
            } else if calendar.isDateInYesterday(start) {
                title = "Yesterday"
            } else {
                title = dayFormatter.string(from: start)
            }
            days.append(Day(id: start, title: title, entries: bucket))
        }

        for entry in entries {
            let start = calendar.startOfDay(for: entry.date)
            if start != currentStart {
                close()
                currentStart = start
                bucket = []
            }
            bucket.append(entry)
        }
        close()
        return days
    }

    // MARK: - Filtering

    private var filtered: [DictationEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return history.entries }
        return history.entries.filter {
            $0.finalText.lowercased().contains(needle)
                || $0.rawText.lowercased().contains(needle)
                || $0.targetApp.lowercased().contains(needle)
        }
    }
}

// MARK: - Row

struct HistoryRow: View {

    let entry: DictationEntry
    let showOriginal: Bool
    let onTeach: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false
    @State private var copied = false

    init(
        entry: DictationEntry,
        showOriginal: Bool,
        onTeach: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.entry = entry
        self.showOriginal = showOriginal
        self.onTeach = onTeach
        self.onDelete = onDelete
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Text(HistoryRow.timeFormatter.string(from: entry.date))
                    .font(.incantCaption)
                    .foregroundColor(Theme.textTertiary)

                MetaBadge(text: entry.targetApp)
                MetaBadge(text: String(format: "%.0fs", max(1, entry.audioSeconds.rounded())))

                if entry.cleanupApplied {
                    AccentBadge(text: "Refined", systemImage: "sparkles")
                }

                Spacer(minLength: 0)

                // Always laid out and only faded in. Adding and removing them
                // on hover changed the row's height, so the list jumped under
                // the pointer.
                HStack(spacing: Space.xxs) {
                    Button {
                        onTeach()
                    } label: {
                        Image(systemName: "character.book.closed")
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Fix a misheard word")
                    .accessibilityLabel("Fix a misheard word")

                    Button {
                        copy()
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Copy")
                    .accessibilityLabel("Copy")

                    Button {
                        onDelete()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Delete")
                    .accessibilityLabel("Delete")
                }
                .opacity(hovering || copied ? 1 : 0)
                .allowsHitTesting(hovering || copied)
            }

            Text(displayedText)
                .font(.incantBody)
                .foregroundColor(showOriginal && entry.cleanupChangedText ? Theme.textSecondary : Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if showOriginal && entry.cleanupApplied && !entry.cleanupChangedText {
                Text("Nothing needed changing in this one.")
                    .font(.incantCaption)
                    .foregroundColor(Theme.textTertiary)
            }
        }
        .cardStyle(fill: hovering ? Theme.cardRaised : Theme.card)
        .onHover { hovering = $0 }
        // The same actions for keyboard and right click users, who never
        // see the hover buttons.
        .contextMenu {
            Button("Copy") { copy() }
            Button("Fix a misheard word\u{2026}") { onTeach() }
            Divider()
            Button("Delete", role: .destructive) { onDelete() }
        }
    }

    private var displayedText: String {
        showOriginal ? entry.rawText : entry.finalText
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(displayedText, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
    }
}
