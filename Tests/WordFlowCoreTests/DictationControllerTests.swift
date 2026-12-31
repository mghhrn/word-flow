import Foundation
import Synchronization
import Testing
@testable import WordFlowCore

private final class FakeRecorder: AudioRecording {
    let log = Mutex<[String]>([])
    let failure: RecorderError?
    let hearing: Mutex<Bool>
    init(failure: RecorderError? = nil, hearing: Bool = true) { self.failure = failure; self.hearing = Mutex(hearing) }
    var level: Float { 0 }
    var isHearing: Bool { hearing.withLock { $0 } }
    func start(device: String?) async throws {
        log.withLock { $0.append("start") }
        if let failure { throw failure }
    }
    func soFar() async -> [Float] { [] }
    func stop() async -> [Float] { log.withLock { $0.append("stop"); return [Float($0.count)] } }
    func cancel() async { log.withLock { $0.append("cancel") } }
}

/// Answers with the text and delay queued for each call.
private actor FakeEngine: SpeechEngine {
    var answers: [(String, Duration)]
    var loads: [String] = []
    var steps = 0
    var broken: Set<String> = []
    init(_ answers: [(String, Duration)], broken: Set<String> = []) { self.answers = answers; self.broken = broken }
    func load(_ model: SpeechModel) async throws {
        if broken.contains(model.id) { throw EngineError.badModel("test") }
        if loads.last != model.id { loads.append(model.id) }
    }
    func workAhead(_ samples: [Float], language: String, words: [String], draft: Draft) async throws -> Bool {
        steps += 1
        return steps % 3 != 0
    }
    func transcribe(_ samples: [Float], language: String, words: [String], draft: Draft) async throws -> String {
        let (text, delay) = answers.removeFirst()
        try await Task.sleep(for: delay)
        return "\(text)/\(language)/\(loads.last ?? "-")"
    }
}

@MainActor private final class FakeInserter: TextInserting {
    var delivered: ContinuousClock.Instant?
    var inserted: [String] = []
    var result = InsertionResult.inserted
    func insert(_ text: String, language: String, method: InsertionMethod) async -> InsertionResult {
        try? await Task.sleep(for: .milliseconds(5))
        inserted.append(text)
        return result
    }
}

@MainActor
struct DictationControllerTests {
    private final class World {
        var language = "en"
        var pack = "a"
        var secure = false
        var method = InsertionMethod.paste
        var notices: [DictationController.Notice] = []
        var failed: [String] = []
        let inserter = FakeInserter()
    }
    private let world = World()

    private func model(_ id: String) -> SpeechModel { SpeechModel(id: id, file: URL(filePath: "/none"), codes: []) }

    private func controller(_ recorder: FakeRecorder = FakeRecorder(), _ engine: FakeEngine) -> DictationController {
        let world = world
        let controller = DictationController(
            recorder: recorder, engine: engine, inserter: world.inserter,
            surroundings: .init(
                plan: { .success(.init(microphone: nil, language: world.language, model: self.model(world.pack), words: [])) },
                isSecure: { world.secure }, method: { world.method }, modelFailed: { world.failed.append($0.id) }))
        controller.onNotice = { world.notices.append($0) }
        return controller
    }

    private func settle(_ controller: DictationController) async throws {
        for _ in 0..<400 where controller.phase != .idle { try await Task.sleep(for: .milliseconds(5)) }
        #expect(controller.phase == .idle)
    }

    @Test func insertsInTheOrderSpoken() async throws {
        let c = controller(.init(), FakeEngine([("one", .milliseconds(60)), ("two", .zero), ("three", .milliseconds(10))]))
        for _ in 0..<3 { await c.handle(.start); await c.handle(.finish) }
        #expect(c.phase == .processing)
        try await settle(c)
        #expect(world.inserter.inserted == ["one/en/a", "two/en/a", "three/en/a"])
        #expect(c.lastTranscript == "three/en/a")
    }

    @Test func switchingLanguageLeavesTheCurrentDictationAlone() async throws {
        let engine = FakeEngine([("one", .milliseconds(10)), ("two", .zero)])
        let c = controller(.init(), engine)
        await c.handle(.start)
        world.language = "fa"; world.pack = "b"
        c.prepare(model("b"))
        await c.handle(.finish)
        await c.handle(.start)
        await c.handle(.finish)
        try await settle(c)
        #expect(world.inserter.inserted == ["one/en/a", "two/fa/b"])
        #expect(await engine.loads == ["a", "b"])
    }

    @Test func worksAheadOnlyWhileRecording() async throws {
        let engine = FakeEngine([("one", .zero)])
        let c = controller(.init(), engine)
        await c.handle(.start)
        for _ in 0..<400 where await engine.steps < 3 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await engine.steps >= 3)
        await c.handle(.finish)
        try await settle(c)
        let steps = await engine.steps
        try await Task.sleep(for: .milliseconds(600))
        #expect(await engine.steps == steps)
        #expect(world.inserter.inserted == ["one/en/a"])
    }

    @Test func showsRecordingOnlyOnceTheMicrophoneHears() async throws {
        let recorder = FakeRecorder(hearing: false)
        let c = controller(recorder, FakeEngine([("one", .zero)]))
        await c.handle(.start)
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.phase == .idle)
        recorder.hearing.withLock { $0 = true }
        for _ in 0..<400 where c.phase != .recording { try await Task.sleep(for: .milliseconds(5)) }
        #expect(c.phase == .recording)
        await c.handle(.finish)
        try await settle(c)
        #expect(world.inserter.inserted == ["one/en/a"])
    }

    @Test(arguments: [HoldKeyMachine.Action.finish, .cancel])
    func neverShowsRecordingAfterAnEarlyRelease(_ end: HoldKeyMachine.Action) async throws {
        let recorder = FakeRecorder(hearing: false)
        let c = controller(recorder, FakeEngine([("one", .zero)]))
        await c.handle(.start)
        await c.handle(end)
        recorder.hearing.withLock { $0 = true }
        for _ in 0..<20 {
            #expect(c.phase != .recording)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(c.phase == .idle)
        #expect(recorder.log.withLock { $0 } == ["start", end == .cancel ? "cancel" : "stop"])
    }

    @Test func cancelInsertsNothing() async throws {
        let recorder = FakeRecorder()
        let c = controller(recorder, FakeEngine([]))
        await c.handle(.start)
        await c.handle(.cancel)
        #expect(c.phase == .idle)
        #expect(recorder.log.withLock { $0 } == ["start", "cancel"])
        #expect(world.notices.isEmpty)
    }

    @Test func neverRecordsInSecureFields() async {
        world.secure = true
        let recorder = FakeRecorder()
        let c = controller(recorder, FakeEngine([]))
        await c.handle(.start)
        await c.handle(.finish)
        #expect(recorder.log.withLock { $0 }.isEmpty)
        #expect(world.notices == [.secure])
    }

    @Test func keepsTheTextWhenInsertionFails() async throws {
        world.inserter.result = .ignored
        let c = controller(.init(), FakeEngine([("one", .zero)]))
        await c.handle(.start); await c.handle(.finish)
        try await settle(c)
        #expect(c.lastTranscript == "one/en/a")
        #expect(world.notices == [.notInserted])
    }

    @Test func missingMicrophoneIsExplained() async {
        let c = controller(FakeRecorder(failure: .noMicrophone), FakeEngine([]))
        await c.handle(.start)
        #expect(c.phase == .idle)
        #expect(world.notices == [.noMicrophone])
    }

    @Test func damagedModelIsReported() async throws {
        let c = controller(.init(), FakeEngine([], broken: ["a"]))
        await c.handle(.start); await c.handle(.finish)
        try await settle(c)
        #expect(world.failed == ["a"])
        #expect(world.inserter.inserted.isEmpty)
    }
}
