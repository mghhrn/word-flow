import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import WordFlowCore

struct GeneralView: View {
    let model: AppModel
    @State private var microphones = Microphone.connected
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Picker("Hold to dictate", selection: $settings.holdKey) {
                    ForEach(HoldKey.allCases, id: \.self) { Text($0.title) }
                }
                .onChange(of: settings.holdKey) { model.holdKeyChanged() }
                if settings.holdKey == .fn {
                    HStack {
                        Text("macOS may also react to this key. To stop that, set “Press 🌐 key to” to Do Nothing.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Keyboard Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
                        }
                    }
                }
                Picker("Microphone", selection: $settings.microphone) {
                    Text("System Default").tag(String?.none)
                    ForEach(microphones) { Text($0.name).tag(String?.some($0.id)) }
                    if let chosen = settings.microphone, !microphones.contains(where: { $0.id == chosen }) {
                        Text("Not Connected").tag(String?.some(chosen))
                    }
                }
                LabeledContent("Switch language") { ShortcutField(model: model) }
            }
            Section {
                Toggle("Start at login", isOn: $startsAtLogin)
                    .onChange(of: startsAtLogin) { _, wanted in setLogin(wanted) }
                if loginNeedsApproval {
                    HStack {
                        Text("Allow Word Flow in Login Items to finish.").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                Toggle("Play sounds", isOn: $settings.playsSounds)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refresh() }
    }

    private func refresh() {
        microphones = Microphone.connected
        startsAtLogin = SMAppService.mainApp.status == .enabled
        loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    }

    private func setLogin(_ wanted: Bool) {
        guard wanted != (SMAppService.mainApp.status == .enabled) else { return }
        try? wanted ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        refresh()
    }
}

/// Shows the shortcut and records a new one when clicked. Delete turns it off, Escape keeps the old one.
private struct ShortcutField: View {
    let model: AppModel
    @State private var monitor: Any?
    @State private var isTaken = false

    private var title: String {
        if monitor != nil { return isTaken ? "In use, try another" : "Type shortcut" }
        return model.settings.languageShortcut?.label ?? "None"
    }

    var body: some View {
        Button(title) { monitor == nil ? begin() : end() }
            .help("Click, then press the new shortcut. Delete turns it off.")
            .accessibilityLabel("Switch language shortcut, \(title)")
            .onDisappear(perform: end)
    }

    private func begin() {
        isTaken = false
        model.suspendLanguageShortcut(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let plain = event.modifierFlags.isDisjoint(with: [.control, .option, .command])
            switch Int(event.keyCode) {
            case kVK_Escape where plain: end()
            case kVK_Delete where plain: finish(nil)
            default:
                if let shortcut = KeyShortcut(keyCode: event.keyCode, flags: event.modifierFlags) { finish(shortcut) }
            }
            return nil
        }
    }

    private func finish(_ shortcut: KeyShortcut?) {
        if model.setLanguageShortcut(shortcut) { end() } else { isTaken = true }
    }

    private func end() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        model.suspendLanguageShortcut(false)
    }
}
