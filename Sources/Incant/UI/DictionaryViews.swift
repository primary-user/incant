import SwiftUI

/// The Dictionary card in Settings. Add a word, optionally with what Incant
/// keeps writing instead, and see everything it knows.
struct DictionaryCard: View {

    @ObservedObject private var settings = AppSettings.shared

    @State private var newWord = ""
    @State private var newHeardAs = ""

    var body: some View {
        SectionCard(
            title: "Dictionary",
            subtitle: "Names, brands and words Incant should always spell your way.",
            systemImage: "character.book.closed"
        ) {
            VStack(alignment: .leading, spacing: Space.md) {
                addRow

                if settings.dictionary.isEmpty {
                    Text("No words yet. Tip: right click anything in History and choose Fix a misheard word.")
                        .font(.incantCallout)
                        .foregroundColor(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(settings.dictionary.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { CardDivider() }
                            row(entry)
                        }
                    }
                }
            }
        }
    }

    private var addRow: some View {
        HStack(alignment: .bottom, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: Space.xs) {
                FieldLabel("Word", nil)
                PlainField(placeholder: "Incant", text: $newWord)
                    .onSubmit(add)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                FieldLabel("Usually heard as", nil)
                PlainField(placeholder: "in can't (optional)", text: $newHeardAs)
                    .onSubmit(add)
            }
            Button("Add", action: add)
                .buttonStyle(AccentButtonStyle())
                .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func row(_ entry: DictionaryEntry) -> some View {
        HStack(alignment: .center, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(entry.word)
                    .font(.incantHeadline)
                    .foregroundColor(Theme.text)
                if !entry.heardAs.isEmpty {
                    Text("Fixes " + entry.heardAs.map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", "))
                        .font(.incantCallout)
                        .foregroundColor(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Space.sm)
            Button {
                settings.removeFromDictionary(entry)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(IconButtonStyle())
            .help("Remove \(entry.word)")
            .accessibilityLabel("Remove \(entry.word)")
        }
        .padding(.vertical, Space.xs)
    }

    private func add() {
        let word = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        settings.addToDictionary(word: word, heardAs: newHeardAs)
        newWord = ""
        newHeardAs = ""
    }
}

/// Teaching Incant a word from a real mistake, opened from History. The take
/// is shown as Incant heard it, so the wrong words are right there to copy.
struct TeachWordSheet: View {

    let entry: DictationEntry
    let onDone: () -> Void

    @State private var heard = ""
    @State private var meant = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Fix a misheard word")
                    .font(.incantTitle)
                    .foregroundColor(Theme.text)
                Text("Incant will spell it your way from now on.")
                    .font(.incantCallout)
                    .foregroundColor(Theme.textTertiary)
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                FieldLabel("What Incant heard", "Select the wrong words below and copy them, or type them.")
                Text(entry.rawText)
                    .font(.incantBody)
                    .foregroundColor(Theme.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle(padding: Space.sm, fill: Theme.field)
            }

            HStack(alignment: .bottom, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    FieldLabel("Incant heard", nil)
                    PlainField(placeholder: "in can't", text: $heard)
                }
                VStack(alignment: .leading, spacing: Space.xs) {
                    FieldLabel("You meant", nil)
                    PlainField(placeholder: "Incant", text: $meant)
                        .onSubmit(save)
                }
            }

            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                Button("Cancel", action: onDone)
                    .buttonStyle(GhostButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Add to dictionary", action: save)
                    .buttonStyle(AccentButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(meant.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Space.lg)
        .frame(width: 460)
        .background(Theme.background)
    }

    private func save() {
        let word = meant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        AppSettings.shared.addToDictionary(word: word, heardAs: heard)
        onDone()
    }
}
