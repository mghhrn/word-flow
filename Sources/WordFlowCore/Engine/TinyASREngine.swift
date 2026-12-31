import CTinyASR
import Foundation

/// TinyASR behind `SpeechEngine`. Its objects are not thread-safe, so everything runs on this actor's own queue.
public actor TinyASREngine: SpeechEngine {
    /// How the audio is fed to the engine. The app uses the default; the others exist to compare against.
    public enum Mode: String, CaseIterable, Sendable {
        /// Pieces cut at pauses, and the whole recording, combined.
        case checked
        case split, file, session
    }

    private let queue = DispatchSerialQueue(label: "Engine", qos: .userInteractive)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let vad: URL
    private let threads: UInt32
    private let mode: Mode
    private var handle: OpaquePointer?
    private var loaded: SpeechModel?

    public init(vad: URL, threads: Int = 4, mode: Mode = .checked) {
        self.vad = vad
        self.threads = UInt32(threads)
        self.mode = mode
    }

    isolated deinit { tinyasr_free(handle) }

    public func load(_ model: SpeechModel) throws {
        guard model != loaded else { return }
        // Free first: only one model is ever in memory.
        tinyasr_free(handle)
        handle = nil
        loaded = nil
        let new = try Self.reportingError(as: EngineError.badModel) { error, size in
            tinyasr_load_file(model.file.path, vad.path, error, size)
        }
        let present = Set((0..<tinyasr_lang_count(new)).compactMap { tinyasr_lang(new, $0).map { String(cString: $0) } })
        guard present.isSuperset(of: model.codes) else {
            tinyasr_free(new)
            throw EngineError.badModel("Expected \(model.codes), found \(present.sorted())")
        }
        tinyasr_set_threads(new, threads)
        handle = new
        loaded = model
    }

    public func workAhead(_ samples: [Float], language: String, words: [String], draft: Draft) throws -> Bool {
        guard handle != nil, mode == .checked else { return false }
        let context = words.joined(separator: " ")
        let pieces = PauseSplitter.stretches(samples)
        let isLastClosed = PauseSplitter.isLastClosed(pieces, of: samples)
        // What follows a cut in steady speech must have been heard as well.
        func isHeard(_ stretch: PauseSplitter.Stretch) -> Bool {
            !stretch.endsMidSpeech || stretch.range.upperBound + PauseSplitter.Stretch.context <= samples.count
        }
        for stretch in isLastClosed ? pieces[...] : pieces.dropLast()
        where isHeard(stretch) && draft.words(.piece, stretch) == nil {
            _ = try piece(stretch, samples, language, context, draft)
            return true
        }
        for passage in PauseSplitter.passages(pieces, isLastClosed: isLastClosed)
        where passage.isClosed && passage.pieces.count > 1 && isHeard(passage.whole) && draft.words(.passage, passage.whole) == nil {
            _ = try self.passage(passage.whole, isLast: false, samples, language, context, draft)
            return true
        }
        return false
    }

    public func transcribe(_ samples: [Float], language: String, words: [String], draft: Draft) throws -> String {
        guard handle != nil else { throw EngineError.recognition("No model is loaded") }
        let context = words.joined(separator: " ")
        switch mode {
        case .file:
            return try whole(samples, language, context)
        case .session:
            return TranscriptJoiner.text(try recognizeLive(samples, language, context), language: language)
        case .split:
            let stretches = PauseSplitter.stretches(samples)
            let pieces = try stretches.map { try piece($0, samples, language, context, draft) }
            return TranscriptJoiner.join(texts(pieces, stretches, language), language: language)
        case .checked:
            let passages = PauseSplitter.passages(PauseSplitter.stretches(samples), isLastClosed: true)
            // Passages that meet in the middle of steady speech are put together before anything else.
            var runs: [[PauseSplitter.Passage]] = []
            for passage in passages {
                if passage.whole.startsMidSpeech, !runs.isEmpty { runs[runs.count - 1].append(passage) } else { runs.append([passage]) }
            }
            return TranscriptJoiner.joinPassages(try runs.map { run in
                let stretches = run.flatMap(\.pieces)
                let pieces = try stretches.map { try piece($0, samples, language, context, draft) }
                let joined = TranscriptJoiner.join(texts(pieces, stretches, language), language: language)
                guard pieces.count > 1 else { return joined }
                // Pieces lose no words but end a sentence at every pause. A whole passage has better
                // punctuation but can lose the speech after a pause.
                let wholes = try run.map { passage in
                    guard passage.pieces.count > 1 else { return try piece(passage.pieces[0], samples, language, context, draft) }
                    return try self.passage(passage.whole, isLast: passage == passages.last, samples, language, context, draft)
                }
                let whole = TranscriptJoiner.join(texts(wholes, run.map(\.whole), language), language: language)
                return TranscriptJoiner.combine(pieces: joined, whole: whole, language: language)
            }, language: language)
        }
    }

    /// The text of each stretch, without what its neighbours in steady speech have heard too.
    private func texts(_ words: [[RecognizedWord]], _ stretches: [PauseSplitter.Stretch], _ language: String) -> [String] {
        var words = words
        for i in stretches.indices.dropLast() where stretches[i].endsMidSpeech {
            let cut = Double(stretches[i].range.upperBound) / Double(PauseSplitter.sampleRate)
            (words[i], words[i + 1]) = TranscriptJoiner.overlap(words[i], words[i + 1], at: cut)
        }
        return words.map { TranscriptJoiner.text($0, language: language) }
    }

    private func whole(_ samples: [Float], _ language: String, _ context: String) throws -> String {
        TranscriptJoiner.text(try recognize(Self.leadIn + samples, language, context, beam: 0), language: language)
    }

    private func passage(
        _ stretch: PauseSplitter.Stretch, isLast: Bool, _ samples: [Float], _ language: String, _ context: String, _ draft: Draft
    ) throws -> [RecognizedWord] {
        if let words = draft.words(.passage, stretch) { return words }
        // The engine hears a little better with the quiet before and after the speech left in.
        let quiet = PauseSplitter.sampleRate
        let heard = stretch.withContext(in: samples.count)
        let start = heard.lowerBound <= 2 * quiet ? 0 : heard.lowerBound
        let end = isLast ? min(samples.count, heard.upperBound + quiet) : heard.upperBound
        let found = try recognize(Self.leadIn + samples[start..<end], language, context, beam: 0)
        let words = placed(found, at: start)
        draft.note(.passage, stretch, words)
        return words
    }

    private func piece(_ stretch: PauseSplitter.Stretch, _ samples: [Float], _ language: String, _ context: String, _ draft: Draft) throws -> [RecognizedWord] {
        if let words = draft.words(.piece, stretch) { return words }
        let heard = stretch.withContext(in: samples.count)
        let piece = Self.leadIn + samples[heard]
        var found = try recognize(piece, language, context, beam: 0)
        // The wider search sometimes returns nothing where the simple one hears the words.
        if found.isEmpty { found = try recognize(piece, language, context, beam: 1) }
        let words = placed(found, at: heard.lowerBound)
        draft.note(.piece, stretch, words)
        return words
    }

    /// Gives words their time in the recording, for audio that was taken from `start` on.
    private func placed(_ words: [RecognizedWord], at start: Int) -> [RecognizedWord] {
        let offset = Double(start - Self.leadIn.count) / Double(PauseSplitter.sampleRate)
        return words.map { word in
            var word = word
            word.start += offset
            word.end += offset
            return word
        }
    }

    /// Speech right at the start can be missed without a little silence before it.
    private static let leadIn = [Float](repeating: 0, count: PauseSplitter.sampleRate * 3 / 10)

    private func recognize(_ samples: [Float], _ language: String, _ context: String, beam: UInt32) throws -> [RecognizedWord] {
        let file = try Self.reportingError(as: EngineError.recognition) { error, size in
            tinyasr_file_new(handle, language, beam, error, size)
        }
        defer { tinyasr_file_free(file) }
        if !context.isEmpty { tinyasr_file_set_context(file, context, nil, nil, 0) }
        samples.withUnsafeBufferPointer { tinyasr_file_push(file, $0.baseAddress, $0.count) }
        tinyasr_file_finish(file)
        var words: [RecognizedWord] = []
        while let json = tinyasr_file_next(file) {
            words += try Self.decode([RecognizedWord].self, json)
        }
        return words
    }

    private struct Event: Decodable {
        var type: String
        var words: [RecognizedWord]?
    }

    private func recognizeLive(_ samples: [Float], _ language: String, _ context: String) throws -> [RecognizedWord] {
        let session = try Self.reportingError(as: EngineError.recognition) { error, size in
            tinyasr_session_new(handle, language, nil, 0, 0, error, size)
        }
        defer { tinyasr_session_free(session) }
        if !context.isEmpty { tinyasr_session_set_context(session, context, nil, nil, 0) }
        var words: [RecognizedWord] = []
        for start in stride(from: 0, to: samples.count, by: 5120) {
            words += try samples[start..<min(start + 5120, samples.count)].withUnsafeBufferPointer {
                try Self.committed(tinyasr_session_push(session, $0.baseAddress, $0.count))
            }
        }
        words += try Self.committed(tinyasr_session_finish(session))
        return words
    }

    private static func committed(_ json: UnsafePointer<CChar>?) throws -> [RecognizedWord] {
        guard let json else { return [] }
        return try decode([Event].self, json).filter { $0.type == "commit" }.flatMap { $0.words ?? [] }
    }

    // MARK: - C helpers

    /// Calls a TinyASR constructor and turns a NULL result into an error with the engine's own reason.
    private static func reportingError(
        as makeError: (String) -> EngineError, _ make: (UnsafeMutablePointer<CChar>, Int) -> OpaquePointer?
    ) throws -> OpaquePointer {
        try withUnsafeTemporaryAllocation(of: CChar.self, capacity: 512) { buffer in
            buffer.initialize(repeating: 0)
            guard let object = make(buffer.baseAddress!, buffer.count) else {
                throw makeError(String(cString: buffer.baseAddress!))
            }
            return object
        }
    }

    /// Copies the engine's JSON at once: the string is only valid until the next call.
    private static func decode<T: Decodable>(_ type: T.Type, _ json: UnsafePointer<CChar>) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: Data(bytes: json, count: strlen(json)))
        } catch {
            throw EngineError.recognition("Unreadable result")
        }
    }
}
