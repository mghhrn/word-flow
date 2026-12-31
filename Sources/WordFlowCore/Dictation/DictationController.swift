import Foundation
import Observation
import os

/// What one dictation needs to know, fixed at the moment the key goes down.
public struct DictationPlan: Sendable {
    public var microphone: String?
    public var language: String
    public var model: SpeechModel
    public var words: [String]

    public init(microphone: String?, language: String, model: SpeechModel, words: [String]) {
        self.microphone = microphone
        self.language = language
        self.model = model
        self.words = words
    }
}

/// Runs dictations from key press to inserted text. A new one can start while earlier ones are being processed;
/// texts are always inserted in the order they were spoken.
@MainActor @Observable
public final class DictationController {
    public enum Phase: Sendable { case idle, recording, processing }

    /// What the controller asks of the rest of the app.
    public struct Surroundings {
        /// The plan for a new dictation, a message saying why there cannot be one, or nil to stay silent.
        public var plan: @MainActor () -> Result<DictationPlan, Notice>?
        public var isSecure: @MainActor () async -> Bool
        /// How to insert into the app in front right now.
        public var method: @MainActor () -> InsertionMethod
        public var modelFailed: @MainActor (SpeechModel) -> Void

        public init(
            plan: @escaping @MainActor () -> Result<DictationPlan, Notice>?,
            isSecure: @escaping @MainActor () async -> Bool,
            method: @escaping @MainActor () -> InsertionMethod,
            modelFailed: @escaping @MainActor (SpeechModel) -> Void
        ) {
            self.plan = plan
            self.isSecure = isSecure
            self.method = method
            self.modelFailed = modelFailed
        }
    }

    /// A short message for the user.
    public struct Notice: Error, Equatable, Sendable {
        public var text: String
        public init(_ text: String) { self.text = text }

        public static let secure = Notice("Can’t dictate in a secure field")
        public static let noMicrophone = Notice("No microphone found")
        public static let microphoneFailed = Notice("The microphone didn’t start. Try again")
        public static let noSpeech = Notice("Nothing heard")
        public static let failed = Notice("That didn’t work. Try again")
        public static let notInserted = Notice("Not inserted. Copy it from the menu bar")
    }

    /// True once the microphone really hears something, so that nobody starts to speak too early.
    public private(set) var isRecording = false
    private var unfinished = 0
    public var phase: Phase { isRecording ? .recording : unfinished > 0 ? .processing : .idle }
    /// In memory only.
    public private(set) var lastTranscript: String?
    public var onNotice: @MainActor (Notice) -> Void = { _ in }

    /// Durations only. Never what was said.
    private static let timing = Logger(subsystem: "io.github.mghhrn.wordflow", category: "timing")

    private let recorder: any AudioRecording
    private let engine: any SpeechEngine
    private let inserter: any TextInserting
    private let surroundings: Surroundings
    private var current: DictationPlan?
    /// Works on the recording while it goes on, so that less is left to do at the end. Nothing of it is shown.
    private var draft = Draft()
    private var workingAhead: Task<Void, Never>?
    private var listening: Task<Void, Never>?
    private var modelToLoad: SpeechModel?
    private var lastEngineWork: Task<Void, Never>?
    private var lastInsertion: Task<Void, Never>?

    public init(recorder: any AudioRecording, engine: any SpeechEngine, inserter: any TextInserting, surroundings: Surroundings) {
        self.recorder = recorder
        self.engine = engine
        self.inserter = inserter
        self.surroundings = surroundings
    }

    public nonisolated var level: Float { recorder.level }

    /// Handle actions one at a time and in order.
    public func handle(_ action: HoldKeyMachine.Action) async {
        switch action {
        case .start: await start()
        case .finish: await finish()
        case .cancel: await cancel()
        }
    }

    /// Loads a model ahead of time. Never disturbs a dictation that has already begun.
    public func prepare(_ model: SpeechModel) {
        if current != nil {
            modelToLoad = model
        } else {
            enqueue { [engine] in try await engine.load(model) } failed: { $0.surroundings.modelFailed(model) }
        }
    }

    private func start() async {
        guard current == nil else { return }
        let plan: DictationPlan
        switch surroundings.plan() {
        case nil: return
        case .failure(let notice): return onNotice(notice)
        case .success(let value): plan = value
        }
        let pressed = ContinuousClock.now
        if await surroundings.isSecure() { return onNotice(.secure) }
        current = plan
        do {
            try await recorder.start(device: plan.microphone)
            Self.timing.info("microphone on after \(Self.milliseconds(since: pressed)) ms")
            listen(since: pressed)
            workAhead(plan)
        } catch {
            endRecording()
            onNotice(error as? RecorderError == .noMicrophone ? .noMicrophone : .microphoneFailed)
        }
    }

    /// In the background, because the key may be released before the microphone is ready.
    private func listen(since pressed: ContinuousClock.Instant) {
        listening = Task { [recorder] in
            while !recorder.isHearing {
                try? await Task.sleep(for: .milliseconds(10))
                guard !Task.isCancelled else { return }
            }
            guard !Task.isCancelled else { return }
            isRecording = true
            Self.timing.info("sound arriving after \(Self.milliseconds(since: pressed)) ms")
        }
    }

    private func workAhead(_ plan: DictationPlan) {
        let draft = Draft()
        self.draft = draft
        workingAhead = Task { [recorder, engine] in
            while true {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                let samples = await recorder.soFar()
                var didSomething = true
                while didSomething, !Task.isCancelled {
                    didSomething = false
                    // In line with the other engine work. Errors will show again when the dictation is finished.
                    await enqueue {
                        try await engine.load(plan.model)
                    } then: {
                        didSomething = (try? await engine.workAhead(
                            samples, language: plan.language, words: plan.words, draft: draft)) ?? false
                    } failed: { _ in }.value
                }
            }
        }
    }

    private func cancel() async {
        guard current != nil else { return }
        await recorder.cancel()
        endRecording()
    }

    private func finish() async {
        guard let plan = current else { return }
        let released = ContinuousClock.now
        unfinished += 1
        listening?.cancel()
        isRecording = false
        workingAhead?.cancel()
        let samples = await recorder.stop()

        let engine = engine
        let draft = draft
        let ahead = draft.counts.recognized
        var text: String?
        let previousInsertion = lastInsertion
        let recognition = enqueue {
            try await engine.load(plan.model)
        } then: {
            text = try await engine.transcribe(samples, language: plan.language, words: plan.words, draft: draft)
        } failed: {
            $0.surroundings.modelFailed(plan.model)
        }
        lastInsertion = Task {
            await recognition.value
            await previousInsertion?.value
            if let text {
                let seconds = Double(samples.count) / 16_000
                Self.timing.info("\(seconds, format: .fixed(precision: 1)) s of speech ready after \(Self.milliseconds(since: released)) ms, \(ahead) steps done ahead, \(draft.counts.recognized - ahead) at the end")
                await self.insert(text, plan, released: released)
            }
            unfinished -= 1
        }
        endRecording()
    }

    private func endRecording() {
        workingAhead?.cancel()
        workingAhead = nil
        listening?.cancel()
        listening = nil
        isRecording = false
        current = nil
        if let model = modelToLoad {
            modelToLoad = nil
            prepare(model)
        }
    }

    private func insert(_ text: String, _ plan: DictationPlan, released: ContinuousClock.Instant) async {
        guard !text.isEmpty else { return onNotice(.noSpeech) }
        lastTranscript = text
        let method = surroundings.method()
        guard method != .off else { return onNotice(.notInserted) }
        switch await inserter.insert(text, language: plan.language, method: method) {
        case .inserted:
            if let delivered = inserter.delivered {
                Self.timing.info("text taken by the app after \((delivered - released) / .milliseconds(1), format: .fixed(precision: 0)) ms")
            }
        case .secure: onNotice(.secure)
        case .ignored: onNotice(.notInserted)
        }
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        Int((ContinuousClock.now - start) / .milliseconds(1))
    }

    /// Runs engine work strictly one after another.
    @discardableResult
    private func enqueue(
        load: @escaping @MainActor () async throws -> Void,
        then work: (@MainActor () async throws -> Void)? = nil,
        failed loadFailed: @escaping @MainActor (DictationController) -> Void
    ) -> Task<Void, Never> {
        let previous = lastEngineWork
        let task = Task {
            await previous?.value
            do {
                try await load()
            } catch {
                return loadFailed(self)
            }
            do {
                try await work?()
            } catch {
                onNotice(.failed)
            }
        }
        lastEngineWork = task
        return task
    }
}
