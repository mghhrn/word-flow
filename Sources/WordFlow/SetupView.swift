import SwiftUI
import WordFlowCore

/// First launch: the two permissions, then a place to try it.
struct SetupView: View {
    let model: AppModel
    let finish: () -> Void
    @State private var text = ""
    @FocusState private var isTrying: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Hold \(model.settings.holdKey.title), speak, then release.")
                .font(.title3.weight(.semibold))

            VStack(spacing: 0) {
                PermissionRow(
                    symbol: "mic", name: "Microphone", reason: "Hears you only while you hold the key.",
                    granted: model.permissions.microphone, allow: model.permissions.requestMicrophone)
                Divider().padding(.leading, 44)
                PermissionRow(
                    symbol: "keyboard", name: "Accessibility", reason: "Notices the key and inserts the text.",
                    granted: model.permissions.accessibility, allow: model.permissions.requestAccessibility)
            }
            .background(.quinary, in: .rect(cornerRadius: 10))

            TextField("Try it here", text: $text, axis: .vertical)
                .lineLimit(3, reservesSpace: true)
                .textFieldStyle(.roundedBorder)
                .focused($isTrying)
                .disabled(!model.permissions.allGranted)

            HStack {
                Text("Your voice and text stay on this Mac.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: finish)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.permissions.allGranted)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onChange(of: model.permissions.allGranted, initial: true) { _, granted in isTrying = granted }
    }
}

private struct PermissionRow: View {
    let symbol: String
    let name: String
    let reason: String
    let granted: Bool
    let allow: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(reason).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Allowed")
            } else {
                Button("Allow…", action: allow).accessibilityLabel("Allow \(name)")
            }
        }
        .padding(12)
        .accessibilityElement(children: .contain)
    }
}
