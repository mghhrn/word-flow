import AppKit
import Observation
import WordFlowCore

/// Connects the parts of the app.
@MainActor @Observable
final class AppModel {
    struct Warning {
        var title: String
        var fix: @MainActor () -> Void
    }

    let settings: AppSettings
    let permissions = Permissions()
    @ObservationIgnored private(set) var controller: DictationController!
    @ObservationIgnored private(set) var indicator: Indicator!
    @ObservationIgnored private let hotkey: HotkeyMonitor
    @ObservationIgnored private let inserter = TextInserter()
    @ObservationIgnored private var hotkeyRunning = false
    @ObservationIgnored var onStateChange: () -> Void = {}

    private let catalogue = Catalogue.shared

    init(settings: AppSettings = AppSettings()) {
        self.settings = settings
        hotkey = HotkeyMonitor(key: settings.holdKey)
        let resources = Bundle.main.resourceURL!.appending(path: "Models")
        let recorder = Recorder()
        controller = DictationController(
            recorder: recorder,
            engine: TinyASREngine(vad: resources.appending(path: "silero_vad.onnx")),
            inserter: inserter,
            surroundings: .init(
                plan: { [unowned self] in plan() },
                isSecure: { await FocusedField.isSecure() },
                method: { [unowned self] in frontmostMethod },
                modelFailed: { [unowned self] _ in show(.failed) }))
        indicator = Indicator { recorder.level }
        controller.onNotice = { [unowned self] in show($0) }
        inserter.onInserted = { [hotkey] in hotkey.reportNextKey() }
        permissions.onChange = { [unowned self] in permissionsChanged() }
    }

    func start() {
        controller.prepare(model(for: language))
        Task { [unowned self] in
            for await output in hotkey.outputs {
                switch output {
                case .action(let action): await controller.handle(action)
                case .typed: inserter.userTyped()
                }
            }
        }
        watchPhase()
        watchSleepAndLock()
        permissions.refresh()
        permissionsChanged()
    }

    // MARK: - Languages

    var language: Language { catalogue.language(settings.language) ?? catalogue.language(Catalogue.fallbackLanguage)! }
    var installedLanguages: [Language] { catalogue.packs.first { $0.id == Catalogue.bundledPack }!.languages }

    func select(_ language: Language) {
        settings.language = language.code
        controller.prepare(model(for: language))
    }

    private func model(for language: Language) -> SpeechModel {
        let pack = catalogue.pack(containing: language.code)!
        let file = Bundle.main.resourceURL!.appending(path: "Models/\(pack.fileName)")
        return SpeechModel(id: pack.id, file: file, codes: pack.languages.map(\.code))
    }

    // MARK: - Dictation

    private var frontmostMethod: InsertionMethod {
        settings.method(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    private func plan() -> Result<DictationPlan, DictationController.Notice>? {
        guard frontmostMethod != .off else { return nil }
        permissions.refresh()
        guard permissions.microphone else { return .failure(.init("Allow the microphone from the menu bar")) }
        let language = language
        settings.noteUse(of: language.code)
        return .success(DictationPlan(
            microphone: settings.microphone, language: language.code, model: model(for: language), words: settings.words))
    }

    func copyLastTranscript() {
        guard let text = controller.lastTranscript else { return }
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(text, forType: .string)
    }

    func show(_ notice: DictationController.Notice) { indicator.show(message: notice.text) }

    private func watchPhase() {
        let phase = withObservationTracking { controller.phase } onChange: { [weak self] in
            Task { @MainActor in self?.watchPhase() }
        }
        indicator.show(phase, languageCode: settings.usedLanguages.count > 1 ? language.shortCode : nil)
        onStateChange()
    }

    // MARK: - Permissions and system state

    var warning: Warning? {
        if !permissions.accessibility {
            return Warning(title: "Allow Accessibility…") { [permissions] in permissions.requestAccessibility() }
        }
        if !permissions.microphone {
            return Warning(title: "Allow Microphone…") { [permissions] in permissions.requestMicrophone() }
        }
        return nil
    }

    private func permissionsChanged() {
        if permissions.accessibility, !hotkeyRunning {
            hotkeyRunning = true
            Task {
                if await !hotkey.start() { hotkeyRunning = false }
            }
        } else if !permissions.accessibility, hotkeyRunning {
            hotkeyRunning = false
            hotkey.stop()
        }
        onStateChange()
    }

    private func watchSleepAndLock() {
        let interrupt: @Sendable (Notification) -> Void = { [hotkey] _ in hotkey.interrupt() }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: nil, using: interrupt)
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: nil, using: interrupt)
    }
}
