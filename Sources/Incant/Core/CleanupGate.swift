import Foundation

/// Decides whether a transcript needs the cleanup model at all, and tidies
/// what the model sends back.
///
/// Apple's transcriber already capitalizes and punctuates. A short take with
/// no fillers and no self-corrections comes out of it finished, so sending it
/// through a language model can only make it worse. The first field test
/// proved that: four clean sentences went in and four hallucinations came
/// out, because the model was never told that leaving the text alone was a
/// valid answer. Skipping the model when there is nothing to clean removes
/// the riskiest case entirely and saves about a second.
enum CleanupGate {

    /// Past this, run-on speech and grammar slips are likely enough that the
    /// model is worth calling even with no fillers present.
    static let shortTakeWordLimit = 15

    /// Sounds and words that only exist in speech.
    private static let fillerWords: Set<String> = [
        "um", "umm", "uh", "uhh", "uhm", "erm", "er", "ah", "eh",
        "hmm", "hm", "mm", "mhm", "like", "basically", "literally",
        "actually", "sorry"
    ]

    /// Multi-word fillers and the markers people use when they change their
    /// mind mid sentence.
    private static let fillerPhrases: [String] = [
        "you know", "i mean", "sort of", "kind of", "okay so", "ok so",
        "so yeah", "or whatever", "and stuff", "scratch that", "no wait",
        "wait no", "let me rephrase", "i meant", "or rather", "no no"
    ]

    static func needsCleanup(_ raw: String) -> Bool {
        let words = raw.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
            .map(String.init)

        if words.count > shortTakeWordLimit { return true }
        if words.contains(where: { fillerWords.contains($0) }) { return true }

        // A word said twice in a row is a stutter: "the the", "I I".
        for (a, b) in zip(words, words.dropFirst()) where a == b { return true }

        let spaced = " " + words.joined(separator: " ") + " "
        for phrase in fillerPhrases where spaced.contains(" " + phrase + " ") {
            return true
        }
        return false
    }

    // MARK: - Tidying the reply

    static let openTag = "<dictation>"
    static let closeTag = "</dictation>"

    /// Small models like to wrap their answer: echoing the tags, adding quotes,
    /// or opening with "Here is the corrected text:". None of that is speech.
    static func sanitize(_ reply: String, raw: String) -> String {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)

        text = text.replacingOccurrences(of: openTag, with: "")
        text = text.replacingOccurrences(of: closeTag, with: "")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // A first line that announces the answer rather than being it.
        if let newline = text.firstIndex(of: "\n") {
            let first = text[..<newline].lowercased()
            let announces = first.hasSuffix(":")
                && ["here", "corrected", "cleaned", "proofread", "edited", "revised"]
                    .contains(where: { first.contains($0) })
            if announces {
                text = String(text[text.index(after: newline)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Quotes around the whole reply, when the speaker did not open with one.
        let rawOpensQuoted = raw.trimmingCharacters(in: .whitespaces).first.map { "\"\u{201C}".contains($0) } ?? false
        if !rawOpensQuoted, text.count >= 2 {
            let pairs: [(Character, Character)] = [("\"", "\""), ("\u{201C}", "\u{201D}")]
            for (open, close) in pairs where text.first == open && text.last == close {
                text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        return text
    }
}
