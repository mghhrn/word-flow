import Foundation
import Synchronization

/// A language model on disk and the codes it must contain.
public struct SpeechModel: Sendable, Equatable {
    public let id: String
    public let file: URL
    public let codes: [String]

    public init(id: String, file: URL, codes: [String]) {
        self.id = id
        self.file = file
        self.codes = codes
    }
}

public enum EngineError: Error, Equatable {
    /// The file cannot be read, is damaged, or does not hold the expected languages.
    case badModel(String)
    case recognition(String)
}

/// What the app needs from a speech recognizer. One model is loaded at a time.
public protocol SpeechEngine: Sendable {
    /// Makes this the loaded model, replacing the previous one. Does nothing if it already is.
    func load(_ model: SpeechModel) async throws
    /// Does one step of the work on a recording that is still going on and notes it in the draft.
    /// Returns false when there is nothing to do yet.
    func workAhead(_ samples: [Float], language: String, words: [String], draft: Draft) async throws -> Bool
    /// Turns 16 kHz mono audio into text. `words` are names and jargon to favour.
    /// The draft only saves time: whatever in it no longer fits the finished recording is done again.
    func transcribe(_ samples: [Float], language: String, words: [String], draft: Draft) async throws -> String
}

extension SpeechEngine {
    public func transcribe(_ samples: [Float], language: String, words: [String]) async throws -> String {
        try await transcribe(samples, language: language, words: words, draft: Draft())
    }
}

/// Stretches of one dictation that were recognized while it was still being spoken. In memory only.
public final class Draft: Sendable {
    enum Kind { case piece, passage }
    private struct Entry { var kind: Kind; var stretch: PauseSplitter.Stretch; var words: [RecognizedWord] }
    private let entries = Mutex<[Entry]>([])
    private let reused = Atomic(0)

    /// How many stretches were recognized, and how often one was used again. Says nothing about the content.
    public var counts: (recognized: Int, reused: Int) { (entries.withLock { $0.count }, reused.load(ordering: .relaxed)) }

    /// The edges of a stretch move a little as more is heard. They lie in silence, so this much is harmless.
    private static let tolerance = PauseSplitter.sampleRate / 10

    public init() {}

    func words(_ kind: Kind, _ stretch: PauseSplitter.Stretch) -> [RecognizedWord]? {
        let words = entries.withLock { entries in
            entries.last {
                $0.kind == kind && $0.stretch.startsMidSpeech == stretch.startsMidSpeech && $0.stretch.endsMidSpeech == stretch.endsMidSpeech
                    && abs($0.stretch.range.lowerBound - stretch.range.lowerBound) <= Self.tolerance
                    && abs($0.stretch.range.upperBound - stretch.range.upperBound) <= Self.tolerance
            }?.words
        }
        if words != nil { reused.add(1, ordering: .relaxed) }
        return words
    }

    func note(_ kind: Kind, _ stretch: PauseSplitter.Stretch, _ words: [RecognizedWord]) {
        entries.withLock { $0.append(Entry(kind: kind, stretch: stretch, words: words)) }
    }
}
