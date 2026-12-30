import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WordFlowCore

/// Apps where pasting misbehaves or dictation is unwanted.
struct AppsView: View {
    let model: AppModel

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let icon: NSImage
    }

    private var entries: [Entry] {
        model.settings.appMethods.keys.map { id in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            return Entry(
                id: id, name: url.map(Self.name) ?? id,
                icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle))
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func name(_ url: URL) -> String {
        FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: "")
    }

    var body: some View {
        Form {
            Section {
                ForEach(entries) { entry in
                    HStack(spacing: 10) {
                        Image(nsImage: entry.icon).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
                        Text(entry.name)
                        Spacer()
                        Picker(entry.name, selection: method(entry.id)) {
                            Text("Paste").tag(InsertionMethod.paste)
                            Text("Type").tag(InsertionMethod.type)
                            Text("Off").tag(InsertionMethod.off)
                        }
                        .labelsHidden().fixedSize()
                        RemoveButton(name: entry.name) { model.settings.appMethods[entry.id] = nil }
                    }
                }
                LabeledContent(entries.isEmpty ? "All apps use Paste" : "Other apps use Paste") {
                    Button("Add App…", action: chooseApp)
                }
            } footer: {
                Text("If pasting misbehaves in an app, choose Type. It enters the text as keystrokes and never presses Return. Off turns dictation off there.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func method(_ id: String) -> Binding<InsertionMethod> {
        Binding { model.settings.method(for: id) } set: { model.settings.appMethods[id] = $0 }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        if model.settings.appMethods[id] == nil { model.settings.appMethods[id] = .type }
    }
}
