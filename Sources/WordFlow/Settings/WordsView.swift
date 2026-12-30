import SwiftUI
import WordFlowCore

/// Names and jargon the engine should favour.
struct WordsView: View {
    let model: AppModel
    @State private var newWord = ""
    @FocusState private var isAdding: Bool

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Word", text: $newWord, prompt: Text("Add a name or term"))
                        .labelsHidden()
                        .focused($isAdding)
                        .onSubmit(add)
                    Button("Add", action: add).disabled(trimmed.isEmpty)
                }
            } footer: {
                Text("Hints, not guarantees. They help more in some languages than in others. Only about 30 are used at once.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !model.settings.words.isEmpty {
                Section {
                    ForEach(model.settings.words, id: \.self) { word in
                        HStack {
                            Text(word)
                            Spacer()
                            RemoveButton(name: word) { model.settings.words.removeAll { $0 == word } }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var trimmed: String { newWord.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        guard !trimmed.isEmpty else { return }
        model.settings.words.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        model.settings.words.insert(trimmed, at: 0)
        newWord = ""
        isAdding = true
    }
}

/// The quiet minus at the end of a list row.
struct RemoveButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button("Remove", systemImage: "minus.circle", action: action)
            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
            .help("Remove").accessibilityLabel("Remove \(name)")
    }
}
