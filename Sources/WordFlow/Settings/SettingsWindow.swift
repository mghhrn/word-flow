import AppKit
import SwiftUI

/// The settings window: a toolbar of tabs, like the system's own apps.
@MainActor
final class SettingsWindow {
    static let size = NSSize(width: 520, height: 460)
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show() {
        let window = window ?? make()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func make() -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(tab("General", "gearshape", GeneralView(model: model)))
        tabs.addTabViewItem(tab("Languages", "globe", LanguagesView(model: model)))
        tabs.addTabViewItem(tab("Words", "character.book.closed", WordsView(model: model)))
        tabs.addTabViewItem(tab("Apps", "square.grid.2x2", AppsView(model: model)))
        tabs.addTabViewItem(tab("About", "info.circle", AboutView()))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.setContentSize(Self.size)
        window.center()
        return window
    }

    private func tab(_ title: String, _ symbol: String, _ view: some View) -> NSTabViewItem {
        let controller = NSHostingController(rootView: view.frame(width: Self.size.width, height: Self.size.height))
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }
}
