import Foundation

/// Splits a long transcript into pieces small enough for a model to rewrite.
///
/// Splits land on sentence boundaries, so no chunk starts mid thought and the
/// cleanup keeps enough context to read naturally. Both cleanup engines share
/// this: the on device model needs much smaller pieces than a hosted one, so
/// the limits are arguments rather than constants.
enum TextChunker {

    static func split(_ text: String, limit: Int, target: Int) -> [String] {
        guard text.count > limit else { return [text] }

        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { piece, _, _, _ in
            if let piece, !piece.isEmpty { sentences.append(piece) }
        }
        // A wall of words with no punctuation gives nothing to split on, and
        // one oversized chunk beats losing the text.
        if sentences.isEmpty { return [text] }

        var chunks: [String] = []
        var current = ""
        for sentence in sentences {
            if !current.isEmpty && current.count + sentence.count > target {
                chunks.append(current)
                current = ""
            }
            current += sentence
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks.isEmpty ? [text] : chunks
    }
}
