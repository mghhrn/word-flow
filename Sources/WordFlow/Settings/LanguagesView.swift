import SwiftUI
import WordFlowCore

/// Every language, searchable, installed ones first.
struct LanguagesView: View {
    let model: AppModel
    @State private var query = ""
    @State private var packToRemove: Pack?

    private struct Entry: Identifiable {
        let language: Language
        let pack: Pack
        var id: String { language.code }
    }

    private func entries(installed: Bool) -> [Entry] {
        let search = query.trimmingCharacters(in: .whitespaces)
        return model.languages.catalogue.packs
            .flatMap { pack in pack.languages.map { Entry(language: $0, pack: pack) } }
            .filter { (model.languages.state(of: $0.language) == .installed) == installed }
            .filter { search.isEmpty || $0.language.matches(search) }
            .sorted { $0.language.name < $1.language.name }
    }

    var body: some View {
        let installed = entries(installed: true)
        let available = entries(installed: false)
        VStack(spacing: 0) {
            SearchField(text: $query, prompt: "Search languages")
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            Form {
                if !installed.isEmpty {
                    Section("Installed") { ForEach(installed) { row($0) } }
                }
                if !available.isEmpty {
                    Section("Available") { ForEach(available) { row($0) } }
                }
            }
            .formStyle(.grouped)
            .overlay {
                if installed.isEmpty, available.isEmpty { ContentUnavailableView.search(text: query) }
            }
        }
        .confirmationDialog(
            packToRemove.map { "Remove \(names($0.languages))?" } ?? "",
            isPresented: Binding { packToRemove != nil } set: { if !$0 { packToRemove = nil } },
            presenting: packToRemove
        ) { pack in
            Button("Remove", role: .destructive) { model.remove(pack) }
        } message: { pack in
            Text(pack.languages.count > 1 ? "They share one download. You can download it again at any time." : "You can download it again at any time.")
        }
    }

    private func row(_ entry: Entry) -> some View {
        let isOptional = model.languages.isOptional(entry.language)
        return LanguageRow(
            language: entry.language, pack: entry.pack, state: model.languages.state(of: entry.language),
            isActive: entry.language == model.language, isBundled: model.languages.isBundled(entry.pack), isOptional: isOptional,
            select: { model.select(entry.language) },
            download: { if isOptional { model.add(entry.language) } else { model.languages.download(entry.pack) } },
            cancel: { model.languages.cancelDownload(of: entry.pack) },
            // Adding it back is instant, so there is nothing to confirm.
            remove: { if isOptional { model.remove(entry.language) } else { packToRemove = entry.pack } })
    }
}

/// "A", "A and B" or "A, B and 4 more".
func names(_ languages: [Language]) -> String {
    let names = languages.map(\.name)
    return names.count <= 3 ? names.formatted(.list(type: .and)) : "\(names[0]), \(names[1]) and \(names.count - 2) more"
}

private struct LanguageRow: View {
    let language: Language
    let pack: Pack
    let state: LanguageStore.State
    let isActive: Bool
    let isBundled: Bool
    /// In the app's own file, but only listed as installed once added.
    let isOptional: Bool
    let select: () -> Void
    let download: () -> Void
    let cancel: () -> Void
    let remove: () -> Void

    private var canRemove: Bool { !isBundled || isOptional }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(language.name)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 12)
            action
        }
        .frame(minHeight: 36)
        .accessibilityElement(children: .contain)
        .contextMenu {
            if state == .installed, canRemove { Button("Remove…", action: remove) }
        }
    }

    private var detail: String {
        if case .failed(let error) = state { return error.message }
        var parts = language.nativeName == language.name ? [] : [language.nativeName]
        if state != .installed, isOptional {
            parts.append("No download needed")
        } else if state != .installed {
            parts.append(pack.size.formatted(.byteCount(style: .file)))
            let others = pack.languages.filter { $0 != language }
            if !others.isEmpty { parts.append("Includes \(names(others))") }
        } else if isBundled {
            parts.append("Built in")
        } else {
            parts.append(pack.size.formatted(.byteCount(style: .file)))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var action: some View {
        switch state {
        case .available:
            let verb = isOptional ? "Add" : "Download"
            Button(verb, action: download).accessibilityLabel("\(verb) \(language.name)")
        case .failed:
            Button("Try Again", action: download).accessibilityLabel("Download \(language.name) again")
        case .downloading(let fraction):
            ProgressView(value: fraction).frame(width: 80).accessibilityLabel("Downloading \(language.name)")
            Button("Cancel", action: cancel).accessibilityLabel("Cancel downloading \(language.name)")
        case .installed:
            if canRemove {
                Button("Remove", systemImage: "trash", action: remove)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("Remove").accessibilityLabel("Remove \(language.name)")
            }
            if isActive {
                Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                    .frame(width: 58).accessibilityLabel("Selected")
            } else {
                Button("Select", action: select).frame(width: 58).accessibilityLabel("Select \(language.name)")
            }
        }
    }
}

/// The system search field.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        private let text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            text.wrappedValue = (notification.object as? NSSearchField)?.stringValue ?? ""
        }
    }
}
