// Developer tool. Records test clips and measures the engine. Not part of the app.
//
//   wordflow-dev record                 record the test clips into recordings/
//   wordflow-dev compare [folder]       words lost by each way of feeding the engine
//   wordflow-dev bench [file.wav]       time per recognition, 4 threads against 8
//   wordflow-dev ahead [folder]         time left at the end when working ahead
//   wordflow-dev transcribe file.wav [language] [model.tzf] [words...]
//   wordflow-dev install pack folder    downloads a pack for real and loads it
import AVFAudio
import Foundation
import WordFlowCore

let models = URL(filePath: "vendor/models")
let vad = models.appending(path: "silero_vad.onnx")
let english = SpeechModel(id: "en-ru-uk", file: models.appending(path: "en-ru-uk.tzf"), codes: ["en", "ru", "uk"])

/// "|" marks a natural pause. Clips without text are free speech.
let prompts = [
    "Let's meet tomorrow at ten | actually make it eleven | at the office.",
    "I went to the shop | bought some bread and milk | and then walked home in the rain.",
    "The first thing we need | is a list of names. | The second is a date.",
    "Yes. | No. | Maybe later.",
    "Please send the report to Anna | before Friday | and copy me in.",
    "Can you check whether the build passed | because I think | the last test was still running?",
    "Free speech: describe your day, stopping to think once or twice.",
    "Free speech: start talking the instant recording begins, and correct yourself halfway.",
]

func readWav(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
    try file.read(into: input)
    if file.processingFormat == format {
        return Array(UnsafeBufferPointer(start: input.floatChannelData![0], count: Int(input.frameLength)))
    }
    let converter = AVAudioConverter(from: file.processingFormat, to: format)!
    let capacity = AVAudioFrameCount(Double(file.length) * 16_000 / file.processingFormat.sampleRate) + 1024
    let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)!
    nonisolated(unsafe) var remaining: AVAudioPCMBuffer? = input
    converter.convert(to: output, error: nil) { _, status in
        defer { remaining = nil }
        status.pointee = remaining == nil ? .endOfStream : .haveData
        return remaining
    }
    return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
}

func writeWav(_ samples: [Float], to url: URL) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
    buffer.frameLength = buffer.frameCapacity
    samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
}

func words(_ text: String) -> [String] {
    text.lowercased().replacing("’", with: "'").split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
}

/// Reference words missing from the result, and all errors, by edit distance.
func errors(_ reference: [String], _ result: [String]) -> (lost: Int, total: Int) {
    var row = (0...result.count).map { (lost: 0, total: $0) }
    for (i, word) in reference.enumerated() {
        var next = [(lost: i + 1, total: i + 1)]
        for (j, other) in result.enumerated() {
            let match = (row[j].lost, row[j].total + (word == other ? 0 : 1))
            let lost = (row[j + 1].lost + 1, row[j + 1].total + 1)
            let extra = (next[j].lost, next[j].total + 1)
            next.append([match, lost, extra].min { ($0.1, $0.0) < ($1.1, $1.0) }!)
        }
        row = next
    }
    return row.last!
}

func clips(in folder: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
}

func record() async throws {
    guard await AVAudioApplication.requestRecordPermission() else {
        return print("This terminal has no microphone access. Allow it in System Settings > Privacy & Security > Microphone.")
    }
    let folder = URL(filePath: "recordings")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let recorder = Recorder()
    print("\(prompts.count) short clips, saved only in recordings/ on this Mac.\nSpeak naturally. Pause for about half a second at each |.\n")
    for (i, prompt) in prompts.enumerated() {
        print("\(i + 1)/\(prompts.count)  \(prompt)\nPress Return and speak.", terminator: " ")
        _ = readLine()
        try await recorder.start(device: nil)
        print("Recording. Press Return to stop.", terminator: " ")
        _ = readLine()
        let samples = await recorder.stop()
        let base = folder.appending(path: String(format: "%02d", i + 1))
        try writeWav(samples, to: base.appendingPathExtension("wav"))
        if !prompt.hasPrefix("Free speech") {
            try prompt.replacing("| ", with: "").write(to: base.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
        }
        print(String(format: "Saved %.1f s.\n", Double(samples.count) / 16_000))
    }
    print("Done. Tell Claude the clips are ready.")
}

func compare(_ folder: URL) async throws {
    var totals: [TinyASREngine.Mode: (lost: Int, total: Int, of: Int)] = [:]
    var engines: [TinyASREngine.Mode: TinyASREngine] = [:]
    for mode in TinyASREngine.Mode.allCases {
        let engine = TinyASREngine(vad: vad, mode: mode)
        try await engine.load(english)
        engines[mode] = engine
    }
    for clip in try clips(in: folder) {
        let samples = try readWav(clip)
        let reference = try? String(contentsOf: clip.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)
        let pieces = PauseSplitter.pieces(samples).map { String(format: "%.2f-%.2f", Double($0.lowerBound) / 16_000, Double($0.upperBound) / 16_000) }
        print("\n\(clip.lastPathComponent)  \(String(format: "%.1f s", Double(samples.count) / 16_000))  pieces: \(pieces.joined(separator: "  "))")
        if let reference { print("  spoken   \(reference)") }
        for mode in TinyASREngine.Mode.allCases {
            let text = try await engines[mode]!.transcribe(samples, language: "en", words: [])
            var note = "\(words(text).count) words"
            if let reference {
                let e = errors(words(reference), words(text))
                let t = totals[mode] ?? (0, 0, 0)
                totals[mode] = (t.lost + e.lost, t.total + e.total, t.of + words(reference).count)
                note = "lost \(e.lost), errors \(e.total)"
            }
            print("  \(mode.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0)) \(text)  [\(note)]")
        }
    }
    print("")
    for (mode, t) in totals.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
        print("\(mode.rawValue): lost \(t.lost), errors \(t.total), of \(t.of) words")
    }
}

func bench(_ file: URL) async throws {
    let samples = try readWav(file)
    print(String(format: "%.1f s of audio", Double(samples.count) / 16_000))
    for threads in [1, 2, 4, 6, 8, 4, 8] {
        let engine = TinyASREngine(vad: vad, threads: threads)
        let clock = ContinuousClock()
        let load = try await clock.measure { try await engine.load(english) }
        var times: [Duration] = []
        for _ in 0..<15 {
            // A pause between runs, as between real dictations: the cores slow down when idle.
            try await Task.sleep(for: .milliseconds(150))
            try await times.append(clock.measure { _ = try await engine.transcribe(samples, language: "en", words: []) })
        }
        times.sort()
        print("\(threads) threads: median \(times[7].formatted(.units(allowed: [.milliseconds]))), worst \(times[14].formatted(.units(allowed: [.milliseconds]))), load \(load.formatted(.units(allowed: [.milliseconds])))")
    }
}

/// Plays each clip to the engine as if it were being spoken, then times what is left at the end.
func ahead(_ folder: URL) async throws {
    let engine = TinyASREngine(vad: vad)
    try await engine.load(english)
    let recordings = try clips(in: folder).map { ($0.lastPathComponent, try readWav($0)) }
    let clock = ContinuousClock()
    for (name, samples) in recordings + [("all in one", recordings.flatMap(\.1))] {
        let draft = Draft()
        var ahead = Duration.zero, longestStep = Duration.zero
        for end in stride(from: 6400, to: samples.count, by: 6400) {
            var more = true
            while more {
                let step = try await clock.measure {
                    more = try await engine.workAhead(Array(samples[..<end]), language: "en", words: [], draft: draft)
                }
                ahead += step
                longestStep = max(longestStep, step)
            }
        }
        var plain = "", early = ""
        let before = draft.counts.recognized
        let pieces = PauseSplitter.pieces(samples).map { Double($0.count) / 16_000 }
        let left = try await clock.measure { early = try await engine.transcribe(samples, language: "en", words: [], draft: draft) }
        let all = try await clock.measure { plain = try await engine.transcribe(samples, language: "en", words: []) }
        let ms = { (d: Duration) in Int(d / .milliseconds(1)) }
        print("\(name)  \(String(format: "%.1f", Double(samples.count) / 16_000)) s: at the end \(ms(left)) ms instead of \(ms(all)), longest step \(ms(longestStep)), all steps \(ms(ahead))  \(plain == early ? "same text" : "DIFFERENT\n  plain \(plain)\n  early \(early)")")
        print("  \(pieces.count) pieces, longest \(String(format: "%.1f", pieces.max() ?? 0)) s; recognized ahead \(before), at the end \(draft.counts.recognized - before)")
        if name == "all in one" { print(early) }
    }
}

func install(_ id: String, into folder: URL) async throws {
    guard let pack = Catalogue.shared.packs.first(where: { $0.id == id }) else { return print("No such pack") }
    let installer = PackInstaller(folder: folder)
    let start = ContinuousClock.now
    let file = try await PackDownloader().download(Catalogue.shared.downloadURL(for: pack)) { fraction in
        print(Int(fraction * 100), terminator: " ")
    }
    try installer.install(file, as: pack)
    print("\ninstalled in \(ContinuousClock.now - start)")
    // Loading also checks the pack's language codes against the catalogue.
    let engine = TinyASREngine(vad: vad)
    try await engine.load(SpeechModel(id: id, file: installer.file(for: pack), codes: pack.languages.map(\.code)))
    print("codes confirmed: \(pack.languages.map(\.code).joined(separator: ", "))")
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "record": try await record()
case "compare": try await compare(URL(filePath: arguments.count > 1 ? arguments[1] : "recordings"))
case "bench": try await bench(URL(filePath: arguments.count > 1 ? arguments[1] : "recordings/02.wav"))
case "ahead": try await ahead(URL(filePath: arguments.count > 1 ? arguments[1] : "recordings"))
case "transcribe" where arguments.count > 1:
    let language = arguments.count > 2 ? arguments[2] : "en"
    let model = arguments.count > 3 ? SpeechModel(id: "custom", file: URL(filePath: arguments[3]), codes: [language]) : english
    let engine = TinyASREngine(vad: vad)
    try await engine.load(model)
    print(try await engine.transcribe(readWav(URL(filePath: arguments[1])), language: language, words: Array(arguments.dropFirst(4))))
case "install" where arguments.count > 2: try await install(arguments[1], into: URL(filePath: arguments[2]))
default: print("usage: wordflow-dev record | compare [folder] | bench [file.wav] | ahead [folder] | transcribe file.wav [language] [model.tzf] | install pack folder")
}
