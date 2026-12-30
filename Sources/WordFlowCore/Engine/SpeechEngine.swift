import Foundation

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
    /// Turns 16 kHz mono audio into text. `words` are names and jargon to favour.
    func transcribe(_ samples: [Float], language: String, words: [String]) async throws -> String
}
