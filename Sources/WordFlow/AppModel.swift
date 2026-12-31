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
    @ObservationIgnored private var lastPhase = DictationController.Phase.idle
    @ObservationIgnored var onStateChange: () -> Void = {}

    let languages: LanguageStore
    @ObservationIgnored private var languageShortcut: GlobalShortcut!

    init(settings: AppSettings = AppSettings()) {
        self.settings = settings
        hotkey = HotkeyMonitor(key: settings.holdKey)
        let resources = Bundle.main.resourceURL!.appending(path: "Models")
        languages = LanguageStore(bundled: resources, added: settings.addedLanguages)
        let recorder = Recorder()
        controller = DictationController(
            recorder: recorder,
            engine: TinyASREngine(vad: resources.appending(path: "silero_vad.onnx")),
            inserter: inserter,
            surroundings: .init(
                plan: { [unowned self] in plan() },
                isSecure: { await FocusedField.isSecure() },
                method: { [unowned self] in frontmostMethod },
                modelFailed: { [unowned self] in modelFailed($0) }))
        indicator = Indicator { recorder.level }
        controller.onNotice = { [unowned self] in show($0) }
        inserter.onInserted = { [hotkey] in hotkey.reportNextKey() }
        languageShortcut = GlobalShortcut { [unowned self] in selectNextLanguage() }
        permissions.onChange = { [unowned self] in permissionsChanged() }
    }

    func start() {
        checkActiveLanguage()
        controller.prepare(model(for: language))
        languageShortcut.set(settings.languageShortcut)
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

    var language: Language {
        languages.catalogue.language(settings.language) ?? languages.catalogue.language(Catalogue.fallbackLanguage)!
    }

    func select(_ language: Language) {
        settings.language = language.code
        controller.prepare(model(for: language))
    }

    private func selectNextLanguage() {
        let installed = languages.installedLanguages
        let index = installed.firstIndex(of: language) ?? -1
        let next = installed[(index + 1) % installed.count]
        select(next)
        indicator.show(message: next.name)
    }

    func add(_ language: Language) {
        languages.add(language)
        settings.addedLanguages = languages.added
    }

    func remove(_ optional: Language) {
        let wasActive = optional == language
        languages.remove(optional)
        settings.addedLanguages = languages.added
        if wasActive { fallBack(because: "\(optional.name) was removed") }
    }

    func remove(_ pack: Pack) {
        let wasActive = pack.languages.contains(language)
        let name = language.name
        languages.remove(pack)
        if wasActive, languages.state(of: pack) != .installed { fallBack(because: "\(name) was removed") }
    }

    private func modelFailed(_ model: SpeechModel) {
        guard let pack = languages.catalogue.packs.first(where: { $0.id == model.id }) else { return }
        guard !languages.isBundled(pack) else { return show(.init("Word Flow is damaged. Install it again")) }
        languages.markDamaged(pack)
        // Several queued dictations can fail for the same reason: say so once.
        if pack.languages.contains(language) { fallBack(because: "\(language.name) is damaged") }
    }

    private func fallBack(because reason: String) {
        select(languages.catalogue.language(Catalogue.fallbackLanguage)!)
        indicator.show(message: "\(reason). Switched to English")
    }

    private func model(for language: Language) -> SpeechModel {
        languages.model(for: languages.catalogue.pack(containing: language.code)!)
    }

    private func checkActiveLanguage() {
        let saved = languages.catalogue.language(settings.language)
        if saved.map({ languages.state(of: $0) != .installed }) ?? true { fallBack(because: "\(language.name) is missing") }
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
        if settings.playsSounds, phase != lastPhase {
            if phase == .recording { NSSound(named: "Tink")?.play() }
            if lastPhase == .recording { NSSound(named: "Pop")?.play() }
        }
        lastPhase = phase
        indicator.show(phase, languageCode: settings.usedLanguages.count > 1 ? language.shortCode : nil)
        onStateChange()
    }

    // MARK: - Settings

    func holdKeyChanged() { hotkey.setKey(settings.holdKey) }

    /// Returns false, and keeps the old shortcut, when the new one is already taken.
    func setLanguageShortcut(_ shortcut: KeyShortcut?) -> Bool {
        guard languageShortcut.set(shortcut) else {
            languageShortcut.set(settings.languageShortcut)
            return false
        }
        settings.languageShortcut = shortcut
        return true
    }

    /// While a new shortcut is being typed, the old one must not fire.
    func suspendLanguageShortcut(_ suspended: Bool) {
        languageShortcut.set(suspended ? nil : settings.languageShortcut)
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
                guard await !hotkey.start() else { return }
                // Right after access is granted the first attempt can still fail.
                hotkeyRunning = false
                try? await Task.sleep(for: .seconds(1))
                permissionsChanged()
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
