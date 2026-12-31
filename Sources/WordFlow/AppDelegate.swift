import AppKit
import SwiftUI
import WordFlowCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    #if DEBUG
    private let model = AppModel(settings: Screenshots.folder == nil ? AppSettings() : AppSettings(defaults: Screenshots.emptyDefaults))
    #else
    private let model = AppModel()
    #endif
    private var statusItem: StatusItem!
    private var setupWindow: NSWindow?
    private lazy var settingsWindow = SettingsWindow(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        #if DEBUG
        if let folder = Screenshots.folder {
            Task { await Screenshots.run(model, to: folder) }
            return
        }
        #endif
        statusItem = StatusItem(model: model) { [settingsWindow] in settingsWindow.show() }
        model.onStateChange = { [weak self] in self?.statusItem.updateIcon() }
        model.start()
        if !model.settings.hasFinishedSetup { showSetup() }
    }

    /// Opening the app again is the way back when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if model.settings.hasFinishedSetup { settingsWindow.show() } else { showSetup() }
        return false
    }

    private func showSetup() {
        if setupWindow == nil {
            let view = SetupView(model: model) { [weak self] in self?.setupWindow?.close() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Word Flow"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            setupWindow = window
        }
        NSApp.activate()
        setupWindow?.makeKeyAndOrderFront(nil)
    }

    /// However it is closed, setup is over once both permissions are there.
    func windowWillClose(_ notification: Notification) {
        if model.permissions.allGranted { model.settings.hasFinishedSetup = true }
    }
}

/// Never visible, because the app has no menu bar of its own, but it makes Copy, Paste and Close work from the keyboard.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()
        add(to: main, "Word Flow", [("Quit Word Flow", #selector(NSApplication.terminate), "q")])
        add(to: main, "Edit", [
            ("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste), "v"), ("Select All", #selector(NSResponder.selectAll), "a"),
        ])
        add(to: main, "Window", [("Close", #selector(NSWindow.performClose), "w")])
        return main
    }

    private static func add(to main: NSMenu, _ title: String, _ items: [(String, Selector, String)]) {
        let menu = NSMenu(title: title)
        for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
        let item = NSMenuItem()
        item.submenu = menu
        main.addItem(item)
    }
}
