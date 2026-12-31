import Foundation
import Testing
@testable import WordFlowCore

/// Builds recordings out of "speech" (a loud tone) and room noise.
private func audio(_ parts: [(speech: Bool, seconds: Double)], voice: Float = 0.1, noise: Float = 0.001) -> [Float] {
    var generator = SystemRandomNumberGenerator()
    return parts.flatMap { part in
        (0..<Int(part.seconds * 16_000)).map { i in
            let hiss = Float.random(in: -noise...noise, using: &generator)
            return part.speech ? hiss + voice * sin(Float(i) * 0.08) : hiss
        }
    }
}

struct PauseSplitterTests {
    @Test func cutsAtPausesOnly() {
        let pieces = PauseSplitter.pieces(audio([(true, 1), (false, 0.2), (true, 1), (false, 0.5), (true, 1)]))
        #expect(pieces.count == 2)
        #expect(abs(pieces[0].upperBound - Int(2.44 * 16_000)) < 800)
    }

    @Test func piecesAreOrderedAndNeverOverlap() {
        let samples = audio([(false, 0.5), (true, 0.6), (false, 0.33), (true, 0.6), (false, 2), (true, 0.6), (false, 1)])
        let pieces = PauseSplitter.pieces(samples)
        #expect(pieces.count == 3)
        for (a, b) in zip(pieces, pieces.dropFirst()) { #expect(a.upperBound <= b.lowerBound) }
        #expect(pieces.allSatisfy { $0.lowerBound >= 0 && $0.upperBound <= samples.count && !$0.isEmpty })
    }

    @Test func keepsSpeechThatStartsAndEndsAbruptly() {
        let samples = audio([(true, 1), (false, 0.6), (true, 1)])
        let pieces = PauseSplitter.pieces(samples)
        #expect(pieces.first?.lowerBound == 0)
        #expect(pieces.last?.upperBound == samples.count)
    }

    @Test func shortBurstJoinsItsNeighbour() {
        let pieces = PauseSplitter.pieces(audio([(true, 1), (false, 0.4), (true, 0.1), (false, 1), (true, 1)]))
        #expect(pieces.count == 2)
        #expect(pieces[0].upperBound >= Int(1.5 * 16_000))
    }

    /// Six seconds, a gap too short to be a pause, and again.
    @Test func steadySpeechIsCutBetweenWords() {
        let all = audio([(true, 6), (false, 0.2), (true, 6), (false, 0.2), (true, 6)])
        let pieces = PauseSplitter.pieces(all)
        #expect(pieces.count == 3)
        #expect(zip(pieces, pieces.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        #expect((96_000...99_200).contains(pieces[0].upperBound))
        #expect((195_200...198_400).contains(pieces[1].upperBound))
        let stretches = PauseSplitter.stretches(all)
        #expect(stretches.map(\.startsMidSpeech) == [false, true, true])
        #expect(stretches.map(\.endsMidSpeech) == [true, true, false])
        #expect(stretches[1].withContext(in: all.count) == pieces[1].lowerBound - 24_000..<pieces[1].upperBound + 24_000)
        #expect(stretches[2].withContext(in: all.count).upperBound == pieces[2].upperBound)
        // The first cut is already there, in the same place, once enough was heard.
        #expect(PauseSplitter.pieces(Array(all.prefix(160_000))).first == pieces[0])
    }

    @Test func loneShortWordIsKept() {
        #expect(PauseSplitter.pieces(audio([(false, 0.5), (true, 0.12), (false, 0.5)])).count == 1)
    }

    @Test func quietVoiceIsStillSpeech() {
        #expect(PauseSplitter.pieces(audio([(false, 0.5), (true, 1), (false, 0.5), (true, 1)], voice: 0.006, noise: 0.0004)).count == 2)
    }

    @Test func silenceAndEmptyGiveNothing() {
        #expect(PauseSplitter.pieces([]).isEmpty)
        #expect(PauseSplitter.pieces([Float](repeating: 0, count: 16_000)).isEmpty)
        #expect(PauseSplitter.pieces(audio([(false, 2)], noise: 0.0005)).isEmpty)
    }
}

struct PassageTests {
    private func pieces(_ seconds: [(Double, Double)]) -> [PauseSplitter.Stretch] {
        seconds.map { .init(range: Int($0.0 * 16_000)..<Int($0.1 * 16_000)) }
    }

    @Test func shortDictationIsOnePassage() {
        let all = pieces([(0, 3), (3.5, 7)])
        #expect(PauseSplitter.passages(all, isLastClosed: true) == [.init(pieces: all)])
        #expect(PauseSplitter.passages([], isLastClosed: true).isEmpty)
    }

    @Test func endsAtALongerPauseOrWhenTooLong() {
        let long = PauseSplitter.passages(pieces([(0, 5), (5.1, 9), (9.5, 12)]), isLastClosed: false)
        #expect(long.map(\.pieces.count) == [2, 1])
        #expect(long.map(\.isClosed) == [true, false])
        let steady = PauseSplitter.passages(pieces([(0, 9), (9.1, 17), (17.1, 20)]), isLastClosed: false)
        #expect(steady.map(\.pieces.count) == [2, 1])
    }

    /// What was closed early must stay the same as more is heard, or the early work would be wasted.
    @Test func closedPassagesNeverChange() {
        let all = pieces([(0, 4), (4.3, 9), (9.1, 11), (11.6, 15), (15.1, 21), (21.1, 29), (29.5, 30)])
        let final = PauseSplitter.passages(all, isLastClosed: true)
        #expect(final.flatMap(\.pieces) == all)
        for count in 1...all.count {
            for closed in [false, true] {
                let early = PauseSplitter.passages(Array(all.prefix(count)), isLastClosed: closed).filter(\.isClosed)
                #expect(Array(final.prefix(early.count)) == early)
            }
        }
    }

    @Test func draftForgivesSmallShiftsOnly() {
        let draft = Draft()
        draft.note(.piece, .init(range: 16_000..<32_000), [RecognizedWord(text: "one")])
        #expect(draft.words(.piece, .init(range: 16_800..<31_000))?.map(\.text) == ["one"])
        #expect(draft.words(.piece, .init(range: 16_000..<36_000)) == nil)
        #expect(draft.words(.passage, .init(range: 16_000..<32_000)) == nil)
        // A pause that turned out not to be one.
        #expect(draft.words(.piece, .init(range: 16_000..<32_000, endsMidSpeech: true)) == nil)
    }
}

struct TranscriptJoinerTests {
    private func words(_ list: [(String, Bool)]) -> [RecognizedWord] { list.map { RecognizedWord(text: $0.0, join: $0.1) } }

    @Test func spacedLanguages() {
        #expect(TranscriptJoiner.join(["Hello there.", "", "  How are you? "], language: "en") == "Hello there. How are you?")
        #expect(TranscriptJoiner.join(["Привет.", "Как дела?"], language: "ru") == "Привет. Как дела?")
        #expect(TranscriptJoiner.join(["안녕하세요.", "반갑습니다."], language: "ko") == "안녕하세요. 반갑습니다.")
        #expect(TranscriptJoiner.join(["สวัสดี", "ครับ"], language: "th") == "สวัสดี ครับ")
    }

    @Test(arguments: ["zh-Hans", "zh-Hant", "yue", "ja", "ja-Hira"])
    func unspacedLanguages(_ language: String) {
        #expect(TranscriptJoiner.join(["你好。", "再见。"], language: language) == "你好。再见。")
    }

    @Test func latinWordsInsideChinese() {
        #expect(TranscriptJoiner.join(["我用Mac", "mini。"], language: "zh-Hans") == "我用Mac mini。")
        #expect(TranscriptJoiner.join(["我用", "Mac"], language: "zh-Hans") == "我用Mac")
    }

    @Test func lengthCountsWhatWasSaid() {
        #expect(TranscriptJoiner.length("It's ten, maybe 11.", language: "en") == 4)
        #expect(TranscriptJoiner.length("今天天氣很好。", language: "zh-Hant") == 6)
        #expect(TranscriptJoiner.length("", language: "en") == 0)
    }

    @Test(arguments: [
        // Same words: the whole recording's sentences win.
        ("We left early... And took the bus.", "We left early and took the bus.", "We left early and took the bus."),
        // Same number of words: the whole recording heard them in context.
        ("Move it at noon.", "Move it to noon.", "Move it to noon."),
        // A small word lost, and one swallowed by its neighbour.
        ("And then... I had some soup.", "And then add some soup.", "And then I had some soup."),
        ("We are at home. I'm reading now.", "We are at home reading now.", "We are at home. I'm reading now."),
        // Everything after a pause lost.
        ("Bring the blue one. Or the red one.", "Bring the blue one", "Bring the blue one. Or the red one."),
        ("Good morning. Bring the... Blue one.", "Bring the blue one.", "Good morning. Bring the blue one."),
        // Words only the whole recording has are kept too.
        ("Bring one.", "Bring the blue one.", "Bring the blue one."),
        ("Hello.", "", "Hello."), ("", "Hello.", "Hello."), ("", "", ""),
    ])
    func combiningKeepsEveryWord(_ pieces: String, _ whole: String, _ expected: String) {
        #expect(TranscriptJoiner.combine(pieces: pieces, whole: whole, language: "en") == expected)
    }

    @Test func passagesEndAsSentences() {
        #expect(TranscriptJoiner.joinPassages(["It rained...", "Then it stopped...", "for good..."], language: "en")
            == "It rained. Then it stopped for good...")
    }

    @Test func combiningWithoutWordsUsesTheLongerText() {
        #expect(TranscriptJoiner.combine(pieces: "你好。再见。", whole: "你好，再见。", language: "zh-Hans") == "你好，再见。")
        #expect(TranscriptJoiner.combine(pieces: "你好。再见。", whole: "你好。", language: "zh-Hans") == "你好。再见。")
    }

    @Test func joinFlagWins() {
        #expect(TranscriptJoiner.text(words([("ខ្មែ", false), ("រ", true), ("ល្អ", false)]), language: "km") == "ខ្មែរ ល្អ")
        #expect(TranscriptJoiner.text(words([("今", false), ("天", true), ("好", true)]), language: "zh-Hans") == "今天好")
    }

    @Test func steadySpeechIsJoinedAtAWordBothSidesHeard() {
        func heard(_ list: [(String, Double)]) -> [RecognizedWord] { list.map { RecognizedWord(text: $0.0, start: $0.1, end: $0.1 + 0.2) } }
        func joined(_ left: [(String, Double)], _ right: [(String, Double)]) -> String {
            let sides = TranscriptJoiner.overlap(heard(left), heard(right), at: 5)
            return (sides.left + sides.right).map(\.text).joined(separator: " ")
        }
        // "saw" lies on the cut, a little later for one side than for the other.
        #expect(joined([("we", 4.4), ("saw", 4.95), ("that", 5.3)], [("we", 4.4), ("saw", 4.85), ("that", 5.3), ("it", 5.6)]) == "we saw that it")
        // The outermost words of each side are the least certain.
        #expect(joined([("we", 4.4), ("saw", 4.8), ("the", 6)], [("he", 4.4), ("saw", 4.8), ("that", 5.3)]) == "we saw that")
        // Nothing in common: everything up to the cut, and everything after it.
        #expect(joined([("one", 4.2), ("two", 5.2)], [("ten", 4.3), ("six", 5.3)]) == "one six")
        // The same word at another time is another word.
        #expect(joined([("so", 4.0)], [("so", 5.4), ("it", 5.7)]) == "so so it")
        #expect(joined([], []) == "")
    }

    @Test func spaceBeforeContinuedText() {
        #expect(Spacing.needsSpace(before: ".", continuing: false, text: "Next", language: "en"))
        #expect(Spacing.needsSpace(before: "a", continuing: false, text: "Next", language: "en"))
        #expect(!Spacing.needsSpace(before: "", continuing: true, text: "Next", language: "en"))
        #expect(!Spacing.needsSpace(before: " ", continuing: true, text: "Next", language: "en"))
        #expect(!Spacing.needsSpace(before: "(", continuing: true, text: "Next", language: "en"))
        #expect(!Spacing.needsSpace(before: "\n", continuing: true, text: "Next", language: "en"))
        #expect(Spacing.needsSpace(before: nil, continuing: true, text: "Next", language: "en"))
        #expect(!Spacing.needsSpace(before: nil, continuing: false, text: "Next", language: "en"))
        #expect(!Spacing.needsSpace(before: "。", continuing: true, text: "再见", language: "zh-Hans"))
    }
}
