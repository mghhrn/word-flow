#if DEBUG
import AppKit
import SwiftUI
import WordFlowCore

/// Debug builds only: WORDFLOW_SCREENSHOTS=folder makes the app photograph its own screens and quit.
@MainActor
enum Screenshots {
    static var folder: URL? {
        ProcessInfo.processInfo.environment["WORDFLOW_SCREENSHOTS"].map { URL(filePath: $0) }
    }

    static let emptyDefaults: UserDefaults = {
        let defaults = UserDefaults(suiteName: "io.github.mghhrn.wordflow.screenshots")!
        defaults.removePersistentDomain(forName: "io.github.mghhrn.wordflow.screenshots")
        return defaults
    }()

    static func run(_ model: AppModel, to folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Example content, never saved: the app is given its own empty settings for this.
        model.settings.words = ["Kubernetes", "TinyASR", "Zapformer"]
        model.settings.appMethods = ["com.apple.Terminal": .type, "com.apple.TextEdit": .paste, "com.apple.Passwords": .off]
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            for granted in [false, true] {
                model.permissions.pretend(granted: granted)
                await capture(SetupView(model: model) {}, folder.appending(path: "setup-\(granted ? "ready" : "new")-\(name).png"))
            }
            await captureIndicator(folder, name)
            for granted in [false, true] {
                model.permissions.pretend(granted: granted)
                captureMenu(model, folder.appending(path: "menu-\(granted ? "ready" : "warning")-\(name).png"))
            }
            await captureSettings(model, folder, name)
        }
        NSApp.terminate(nil)
    }

    static func capture(_ view: some View, _ file: URL) async {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Word Flow"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(500))
        save([window], file)
        window.close()
    }

    private static func captureMenu(_ model: AppModel, _ file: URL) {
        let status = StatusItem(model: model) {}
        nonisolated(unsafe) let menu = status.menuForScreenshots
        menu.appearance = NSApp.appearance
        // The menu runs its own event loop until it is closed.
        let timer = Timer(timeInterval: 0.6, repeats: false) { _ in
            MainActor.assumeIsolated {
                let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
                let ids = list.filter {
                    $0[kCGWindowOwnerPID as String] as? pid_t == getpid() && $0[kCGWindowLayer as String] as? Int == 101
                }.compactMap { $0[kCGWindowNumber as String] as? Int }
                save(ids, file)
                menu.cancelTrackingWithoutAnimation()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        menu.popUp(positioning: nil, at: NSPoint(x: 400, y: 600), in: nil)
    }

    private static func captureSettings(_ model: AppModel, _ folder: URL, _ appearance: String) async {
        let window = SettingsWindow(model: model).make()
        window.animationBehavior = .none
        guard let tabs = window.contentViewController as? NSTabViewController else { return }
        window.makeKeyAndOrderFront(nil)
        for (i, item) in tabs.tabViewItems.enumerated() {
            tabs.selectedTabViewItemIndex = i
            try? await Task.sleep(for: .milliseconds(600))
            save([window], folder.appending(path: "settings-\(item.label.lowercased())-\(appearance).png"))
        }
        await captureSearch(for: "russian", in: window, tabs, folder.appending(path: "settings-languages-search-\(appearance).png"))
        tabs.selectedTabViewItemIndex = 0
        model.settings.holdKey = .fn
        try? await Task.sleep(for: .milliseconds(600))
        save([window], folder.appending(path: "settings-general-fn-\(appearance).png"))
        model.settings.holdKey = .rightCommand
        window.close()
    }

    private static func captureSearch(for text: String, in window: NSWindow, _ tabs: NSTabViewController, _ file: URL) async {
        guard let index = tabs.tabViewItems.firstIndex(where: { $0.label == "Languages" }) else { return }
        tabs.selectedTabViewItemIndex = index
        try? await Task.sleep(for: .milliseconds(600))
        guard let field = window.contentView.flatMap(searchField) else { return }
        for query in [text, ""] {
            field.stringValue = query
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            try? await Task.sleep(for: .milliseconds(400))
            if !query.isEmpty { save([window], file) }
        }
    }

    private static func searchField(in view: NSView) -> NSSearchField? {
        (view as? NSSearchField) ?? view.subviews.lazy.compactMap(searchField).first
    }

    @MainActor private final class Level { var value: Float = 0 }

    private static func captureIndicator(_ folder: URL, _ appearance: String) async {
        for isDark in [false, true] { await captureIndicator(folder, appearance, overDark: isDark) }
    }

    private static func captureIndicator(_ folder: URL, _ appearance: String, overDark: Bool) async {
        // Something to look through: text, as in a document or a terminal.
        let text = Text(String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 40))
            .foregroundStyle(overDark ? .white : .black).padding(8)
            .frame(width: 480, height: 110, alignment: .top).background(overDark ? Color(white: 0.12) : .white)
        let backdrop = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.contentView = NSHostingView(rootView: text)
        let level = Level()
        let indicator = Indicator { level.value }
        for (name, code, phase, message) in [
            ("recording", nil, DictationController.Phase.recording, nil),
            ("recording-code", "FA", .recording, nil),
            ("processing", "FA", .processing, nil),
            ("message", nil, .idle, "Not inserted. Copy it from the menu bar"),
        ] as [(String, String?, DictationController.Phase, String?)] {
            indicator.show(phase, languageCode: code)
            if let message { indicator.show(message: message) }
            backdrop.setFrame(indicator.panelForScreenshots.frame.insetBy(dx: 0, dy: -19), display: true)
            backdrop.orderFrontRegardless()
            for i in 0..<20 {
                level.value = 0.45 + 0.4 * sin(Float(i) * 1.1)
                try? await Task.sleep(for: .milliseconds(35))
            }
            save([backdrop, indicator.panelForScreenshots], folder.appending(path: "indicator-\(name)-\(appearance)-over-\(overDark ? "dark" : "light").png"))
        }
        indicator.show(.idle, languageCode: nil)
        backdrop.close()
        indicator.panelForScreenshots.orderOut(nil)
    }

    /// Nothing is on screen while the Mac is locked. The window can still draw itself, only without glass.
    private static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    private static func saveDrawn(_ window: NSWindow, _ file: URL) {
        guard let view = window.contentView?.superview ?? window.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: file)
    }

    /// An app may always capture its own windows, without Screen Recording permission.
    static func save(_ windows: [NSWindow], _ file: URL) {
        if isLocked { return saveDrawn(windows.last!, file) }
        save(windows.reversed().map(\.windowNumber), file)
    }

    private static func save(_ windows: [Int], _ file: URL) {
        typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return }
        let ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        let list = ids.withUnsafeBufferPointer { CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), $0.count, nil)! }
        guard let image = unsafeBitCast(symbol, to: Capture.self)(.null, list, 1 << 3)?.takeRetainedValue() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
    }
}
#endif
