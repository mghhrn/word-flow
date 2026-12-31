import Foundation

/// Cuts a recording at its pauses. TinyASR can lose speech that follows a pause inside one recognition (issue #107),
/// so each stretch of speech is recognized on its own.
public enum PauseSplitter {
    public static let sampleRate = 16_000
    static let frame = 320  // 20 ms
    /// A pause at least this long is a cut.
    static let pauseFrames = 16  // 0.32 s
    /// Shorter bursts are joined to a neighbour: alone they are too short to recognize.
    static let shortestFrames = 8  // 0.16 s
    /// Quiet kept around each piece.
    static let marginFrames = 12  // 0.24 s
    /// Someone who speaks without pausing is cut at the quietest moment between these lengths.
    static let steadyFrames = 200...400  // 4 to 8 s

    /// Part of a recording that is recognized on its own.
    struct Stretch: Equatable {
        var range: Range<Int>
        /// Cut without a pause, so what lies beyond must be heard too, to get the words at the edge right.
        var startsMidSpeech = false
        var endsMidSpeech = false

        /// How much is heard beyond such a cut.
        static let context = sampleRate * 3 / 2

        func withContext(in count: Int) -> Range<Int> {
            let start = startsMidSpeech ? max(0, range.lowerBound - Self.context) : range.lowerBound
            let end = endsMidSpeech ? min(count, range.upperBound + Self.context) : range.upperBound
            return start..<end
        }
    }

    /// The pieces between pauses, in order. Empty when nobody spoke.
    public static func pieces(_ samples: [Float]) -> [Range<Int>] { stretches(samples).map(\.range) }

    static func stretches(_ samples: [Float]) -> [Stretch] {
        let levels = levels(samples)
        guard let threshold = threshold(levels) else { return [] }
        var speech: [Range<Int>] = []
        for (index, level) in levels.enumerated() where level > threshold {
            if let last = speech.last, index - last.upperBound < pauseFrames {
                speech[speech.count - 1] = last.lowerBound..<index + 1
            } else {
                speech.append(index..<index + 1)
            }
        }
        speech = joiningShort(speech)

        return speech.enumerated().flatMap { i, range in
            // Never past the middle of a pause, so no sound is recognized twice.
            let floor = i == 0 ? 0 : (speech[i - 1].upperBound + range.lowerBound) / 2
            let ceiling = i == speech.count - 1 ? levels.count : (range.upperBound + speech[i + 1].lowerBound) / 2
            let start = max(floor, range.lowerBound - marginFrames)
            let end = min(ceiling, range.upperBound + marginFrames)
            let parts = cuttingSteadySpeech(start..<end, levels)
            return parts.enumerated().map { i, part in
                Stretch(
                    range: part.lowerBound * frame..<min(part.upperBound * frame, samples.count),
                    startsMidSpeech: i > 0, endsMidSpeech: i < parts.count - 1)
            }
        }
    }

    /// Depends only on where the stretch begins, so the cuts stay where they are as more is heard.
    private static func cuttingSteadySpeech(_ range: Range<Int>, _ levels: [Float]) -> [Range<Int>] {
        let window = 8  // 0.16 s, about the gap between two words
        var result: [Range<Int>] = []
        var start = range.lowerBound
        while range.upperBound - start > steadyFrames.upperBound {
            let candidates = start + steadyFrames.lowerBound...start + steadyFrames.upperBound - window
            let quietest = candidates.min { levels[$0..<$0 + window].reduce(0, +) < levels[$1..<$1 + window].reduce(0, +) }!
            result.append(start..<quietest + window / 2)
            start = quietest + window / 2
        }
        return result + [start..<range.upperBound]
    }

    /// Neighbouring pieces that are recognized together for the sake of their punctuation.
    struct Passage: Equatable {
        var pieces: [Stretch]
        /// More speech cannot change it.
        var isClosed = false
        var whole: Stretch {
            let first = pieces[0], last = pieces[pieces.count - 1]
            return Stretch(
                range: first.range.lowerBound..<last.range.upperBound,
                startsMidSpeech: first.startsMidSpeech, endsMidSpeech: last.endsMidSpeech)
        }
    }

    /// Groups pieces into passages, so that little is left to do when a long dictation ends. A passage ends at a
    /// longer pause once it has some length, or at any pause when it gets too long.
    static func passages(_ pieces: [Stretch], isLastClosed: Bool) -> [Passage] {
        var result: [Passage] = []
        for (i, piece) in pieces.enumerated() {
            if let last = result.last, !last.isClosed {
                result[result.count - 1].pieces.append(piece)
            } else {
                result.append(Passage(pieces: [piece]))
            }
            guard i + 1 < pieces.count || isLastClosed else { break }
            let length = result[result.count - 1].whole.range.count
            let pause = i + 1 < pieces.count ? pieces[i + 1].range.lowerBound - piece.range.upperBound : 0
            if length >= 12 * sampleRate || (length >= 8 * sampleRate && pause >= sampleRate / 4) {
                result[result.count - 1].isClosed = true
            }
        }
        return result
    }

    /// Whether a pause already follows the last piece, so that it is complete.
    static func isLastClosed(_ pieces: [Stretch], of samples: [Float]) -> Bool {
        guard let last = pieces.last else { return false }
        return samples.count - last.range.upperBound >= (pauseFrames - marginFrames) * frame
    }

    private static func joiningShort(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var pendingStart: Int?
        for (i, range) in ranges.enumerated() {
            let start = pendingStart ?? range.lowerBound
            pendingStart = nil
            if range.count >= shortestFrames || ranges.count == 1 {
                result.append(start..<range.upperBound)
                continue
            }
            // Join to the nearer neighbour.
            let before = result.last.map { range.lowerBound - $0.upperBound } ?? .max
            let after = i + 1 < ranges.count ? ranges[i + 1].lowerBound - range.upperBound : .max
            if after < before {
                pendingStart = start
            } else if let last = result.last {
                result[result.count - 1] = last.lowerBound..<range.upperBound
            } else {
                result.append(start..<range.upperBound)
            }
        }
        return result
    }

    /// Loudness of each 20 ms frame in dBFS.
    static func levels(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: frame).map { start in
            let end = min(start + frame, samples.count)
            var energy: Float = 0
            for i in start..<end { energy += samples[i] * samples[i] }
            return 10 * log10(max(energy / Float(end - start), 1e-10))
        }
    }

    /// The level that separates speech from the room, from the recording's own quiet and loud parts.
    static func threshold(_ levels: [Float]) -> Float? {
        guard !levels.isEmpty else { return nil }
        let sorted = levels.sorted()
        let quiet = sorted[sorted.count / 10]
        let loud = sorted[sorted.count * 95 / 100]
        guard loud > -60 else { return nil }  // nothing but room noise
        // Weak consonants sit well below the vowels, so stay close to the noise, but never so far
        // below the voice that breath or hum counts as speech.
        return max(min(quiet + 8, loud - 12), loud - 32)
    }
}
