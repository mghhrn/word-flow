import AppKit
import WordFlowCore

/// The menu bar icon and its menu.
@MainActor
final class StatusItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model: AppModel

    private let showSettings: () -> Void

    #if DEBUG
    var menuForScreenshots: NSMenu { item.menu! }
    #endif

    init(model: AppModel, showSettings: @escaping () -> Void) {
        self.model = model
        self.showSettings = showSettings
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        updateIcon()
    }

    func updateIcon() {
        let (symbol, label) = if model.controller.phase == .recording {
            ("waveform.circle.fill", "Word Flow, recording")
        } else if model.warning != nil {
            ("waveform.badge.exclamationmark", "Word Flow, needs attention")
        } else {
            ("waveform", "Word Flow")
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        image?.isTemplate = true
        item.button?.image = image
        item.button?.setAccessibilityLabel(label)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.permissions.refresh()
        menu.removeAllItems()
        if let warning = model.warning {
            let row = add(to: menu, warning.title) { warning.fix() }
            row.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Warning")
            menu.addItem(.separator())
        }
        addLanguages(to: menu)
        add(to: menu, "Copy Last Transcript") { [model] in model.copyLastTranscript() }
            .isEnabled = model.controller.lastTranscript != nil
        menu.addItem(.separator())
        add(to: menu, "Settings…", key: ",") { [showSettings] in showSettings() }
        add(to: menu, "Quit Word Flow", key: "q") { NSApp.terminate(nil) }
    }

    private func addLanguages(to menu: NSMenu) {
        let submenu = NSMenu()
        for language in model.languages.installedLanguages {
            let row = add(to: submenu, language.name) { [model] in model.select(language) }
            row.state = language.code == model.settings.language ? .on : .off
        }
        let row = NSMenuItem(title: model.language.name, action: nil, keyEquivalent: "")
        row.submenu = submenu
        row.setAccessibilityLabel("Language: \(model.language.name)")
        menu.addItem(row)
    }

    @discardableResult
    private func add(to menu: NSMenu, _ title: String, key: String = "", action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let row = ActionItem(title, key: key, perform: action)
        menu.addItem(row)
        return row
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let perform: @MainActor () -> Void

    init(_ title: String, key: String = "", perform: @escaping @MainActor () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc @MainActor private func run() { perform() }
}
