import Foundation

/// A word Incant should always spell your way: a name, a brand, a bit of
/// jargon the speech model has never heard of.
struct DictionaryEntry: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    /// How it should be written, exactly. "Incant", "DeepSeek", "Keychron".
    var word: String
    /// What the speech model writes instead, when you have seen it go wrong.
    /// "in can't", "in cant". Optional; the word alone still helps.
    var heardAs: [String] = []
}

/// The personal dictionary does three things with each word, because no
/// single one is enough on its own.
///
///   1. Hints. The words go to Apple's speech model as contextual strings,
///      which nudges recognition toward them before anything is written.
///   2. Fixes. After transcription, every "heard as" phrase and every
///      differently capitalised copy of the word is replaced with the word.
///      This is the dependable part: it works even when the hint does not.
///   3. Protection. Refining is told to keep these spellings, so the model
///      does not "correct" Incant back into something it knows.
enum PersonalDictionary {

    /// The words alone, for the speech model's contextual hints.
    static func hints(from entries: [DictionaryEntry]) -> [String] {
        entries.map { $0.word.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// One line for the refining instructions, or nil with an empty dictionary.
    /// Capped, so a long list cannot crowd the on device model's small window.
    static func promptNote(for entries: [DictionaryEntry]) -> String? {
        let words = hints(from: entries).prefix(60)
        guard !words.isEmpty else { return nil }
        return "These words are spelled exactly as written here. Keep them that way: "
            + words.joined(separator: ", ") + "."
    }

    /// Rewrites a transcript with the dictionary applied. Returns the new text
    /// and how many spots actually changed, for the log.
    static func apply(_ entries: [DictionaryEntry], to text: String) -> (text: String, fixes: Int) {
        guard !entries.isEmpty, !text.isEmpty else { return (text, 0) }

        // Every phrase that should become a word, longest first, so "in can't"
        // is replaced before a shorter phrase inside it gets the chance.
        var rules: [(phrase: String, word: String)] = []
        for entry in entries {
            let word = entry.word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else { continue }
            rules.append((word, word))
            for heard in entry.heardAs {
                let phrase = heard.trimmingCharacters(in: .whitespacesAndNewlines)
                if !phrase.isEmpty { rules.append((phrase, word)) }
            }
        }
        rules.sort { $0.phrase.count > $1.phrase.count }

        var result = text
        var fixes = 0
        for rule in rules {
            guard let regex = try? NSRegularExpression(
                pattern: pattern(for: rule.phrase),
                options: [.caseInsensitive]
            ) else { continue }

            let whole = NSRange(result.startIndex..., in: result)
            let matches = regex.matches(in: result, range: whole)
            guard !matches.isEmpty else { continue }

            // Back to front, so earlier ranges stay valid while later ones change.
            let mutable = NSMutableString(string: result)
            for match in matches.reversed() {
                let found = mutable.substring(with: match.range)
                guard found != rule.word else { continue }
                mutable.replaceCharacters(in: match.range, with: rule.word)
                fixes += 1
            }
            result = mutable as String
        }
        return (result, fixes)
    }

    /// A pattern for a phrase that tolerates how speech models vary it:
    /// any case, any run of spaces or hyphens between words, and an
    /// apostrophe that may or may not be there. It only ever matches whole
    /// words, so "incantation" is safe from "incant".
    static func pattern(for phrase: String) -> String {
        let tokens = phrase
            .split(whereSeparator: { $0.isWhitespace || $0 == "-" })
            .map(String.init)
        // One pass per character. Swapping apostrophes after escaping would
        // also rewrite the curly apostrophe inside the class it just inserted.
        let parts = tokens.map { token -> String in
            var piece = ""
            for character in token {
                if character == "'" || character == "\u{2019}" {
                    piece += "['\u{2019}]?"
                } else {
                    piece += NSRegularExpression.escapedPattern(for: String(character))
                }
            }
            return piece
        }
        let body = parts.joined(separator: "[\\s\\-]+")
        return "(?<![\\p{L}\\p{N}])" + body + "(?![\\p{L}\\p{N}])"
    }
}
