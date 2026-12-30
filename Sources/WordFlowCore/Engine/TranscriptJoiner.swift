import Foundation

/// A word as the engine reports it. `join` means it is written without a space before it.
struct RecognizedWord: Decodable, Equatable {
    var text: String
    var start: Double = 0
    var end: Double = 0
    var join: Bool?
}

/// Turns recognized words and pieces into one text.
enum TranscriptJoiner {
    /// Languages written without spaces between sentences or words.
    private static let unspaced: Set<String> = ["zh", "yue", "ja"]

    static func usesSpaces(_ language: String) -> Bool {
        let base = language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? language
        return !unspaced.contains(base.lowercased())
    }

    static func text(_ words: [RecognizedWord], language: String) -> String {
        words.reduce(into: "") { text, word in
            if !text.isEmpty, word.join != true, needsSpace(text, word.text, language) { text += " " }
            text += word.text
        }
    }

    static func join(_ pieces: [String], language: String) -> String {
        pieces.reduce(into: "") { text, piece in
            let piece = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { return }
            if !text.isEmpty, needsSpace(text, piece, language) { text += " " }
            text += piece
        }
    }

    /// How much was said: words, or characters where words are not separated.
    static func length(_ text: String, language: String) -> Int {
        if !usesSpaces(language) || ["th", "lo", "km", "my"].contains(language) { return text.count { $0.isLetter || $0.isNumber } }
        return text.split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }.count
    }

    /// Chinese and Japanese take no space, except between two words in Latin letters.
    static func needsSpace(_ before: String, _ after: String, _ language: String) -> Bool {
        if usesSpaces(language) { return true }
        guard let last = before.last, let first = after.first else { return false }
        let punctuation = ".,!?;:"
        return first.isASCII && (first.isLetter || first.isNumber)
            && last.isASCII && (last.isLetter || last.isNumber || punctuation.contains(last))
    }
}
