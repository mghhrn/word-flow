import Foundation

/// A word as the engine reports it. `join` means it is written without a space before it.
struct RecognizedWord: Decodable, Equatable {
    var text: String
    var start: Double = 0
    var end: Double = 0
    var join: Bool?

    var middle: Double { (start + end) / 2 }
}

/// Turns recognized words and pieces into one text.
enum TranscriptJoiner {
    /// Languages written without spaces between sentences or words.
    private static let unspaced: Set<String> = ["zh", "yue", "ja"]

    static func usesSpaces(_ language: String) -> Bool {
        let base = language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? language
        return !unspaced.contains(base.lowercased())
    }

    /// Joins two recognitions of steady speech that overlap around a cut: goes over from one to the other at a word
    /// both of them heard. A word right on the cut would otherwise get lost or be there twice.
    static func overlap(_ left: [RecognizedWord], _ right: [RecognizedWord], at cut: Double) -> (left: [RecognizedWord], right: [RecognizedWord]) {
        var best: (left: Int, right: Int, cost: Double)?
        for (i, l) in left.enumerated() where abs(l.middle - cut) < 1.5 && !bare(l.text).isEmpty {
            for (j, r) in right.enumerated() where abs(l.middle - r.middle) < 0.3 && bare(l.text) == bare(r.text) {
                let cost = abs(l.middle - cut) + 2 * abs(l.middle - r.middle)
                if cost < best?.cost ?? .infinity { best = (i, j, cost) }
            }
        }
        if let best { return (Array(left[...best.left]), Array(right[(best.right + 1)...])) }
        return (left.filter { $0.middle < cut }, right.filter { $0.middle >= cut })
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

    /// Passages meet at a longer pause, where the engine may have written "..." although a new sentence follows.
    static func joinPassages(_ passages: [String], language: String) -> String {
        join(passages.enumerated().map { i, passage in
            guard passage.hasSuffix("..."), i + 1 < passages.count else { return passage }
            let next = passages[i + 1].first
            return withoutHesitation(passage) + (next?.isUppercase == true ? "." : "")
        }, language: language)
    }

    /// The whole recording has the better sentences, the pieces have every word. Takes the whole recording's
    /// text and puts back the words that only the pieces have.
    static func combine(pieces: String, whole: String, language: String) -> String {
        guard separatesWords(language) else {
            return length(whole, language: language) >= length(pieces, language: language) ? whole : pieces
        }
        let whole = whole.split(separator: " ").map(String.init)
        let pieces = pieces.split(separator: " ").map(String.init)
        let difference = pieces.map(bare).difference(from: whole.map(bare))
        var onlyWhole = Set<Int>(), onlyPieces = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): onlyWhole.insert(offset)
            case .insert(let offset, _, _): onlyPieces.insert(offset)
            }
        }

        var result: [String] = []
        var w = 0, p = 0
        while w < whole.count || p < pieces.count {
            // A stretch where the two disagree, up to the next word they share.
            let fromWhole = whole[w...].indices.prefix { onlyWhole.contains($0) }.map { whole[$0] }
            let fromPieces = pieces[p...].indices.prefix { onlyPieces.contains($0) }.map { pieces[$0] }
            if fromPieces.count { !bare($0).isEmpty } > fromWhole.count { !bare($0).isEmpty } {
                // The sentence may have ended just before the words that were lost.
                if p > 0, let last = result.last, last.last?.isPunctuation == false, bare(last) == bare(pieces[p - 1]) {
                    result[result.count - 1] = withoutHesitation(pieces[p - 1])
                }
                result += fromPieces.map(withoutHesitation).filter { !$0.isEmpty }
            } else {
                result += fromWhole
            }
            w += fromWhole.count
            p += fromPieces.count
            if w < whole.count, p < pieces.count { result.append(whole[w]) }
            w += 1
            p += 1
        }
        return result.joined(separator: " ")
    }

    /// A word without case and punctuation, to compare two transcripts.
    private static func bare(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The engine writes "..." where a piece stops in the middle of a sentence.
    private static func withoutHesitation(_ word: String) -> String {
        for dots in ["...", "…"] where word.hasSuffix(dots) { return String(word.dropLast(dots.count)) }
        return word
    }

    private static func separatesWords(_ language: String) -> Bool {
        usesSpaces(language) && !["th", "lo", "km", "my"].contains(language)
    }

    /// How much was said: words, or characters where words are not separated.
    static func length(_ text: String, language: String) -> Int {
        if !separatesWords(language) { return text.count { $0.isLetter || $0.isNumber } }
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
