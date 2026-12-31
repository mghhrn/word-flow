import SwiftUI

struct AboutView: View {
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private let notices = Bundle.main.url(forResource: "Notices", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    @State private var showsLicences = false

    var body: some View {
        Form {
            Section { LabeledContent("Word Flow", value: "Version \(version)") }
            Section("Privacy") {
                Text("Your voice and text never leave this Mac. The microphone is on only while you hold the key, and nothing you say is saved. Word Flow goes online only to download a language you choose.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Licences") {
                LabeledContent("Word Flow", value: "Apache 2.0")
                LabeledContent("TinyASR", value: "Apache 2.0")
                LabeledContent("Silero VAD", value: "MIT")
                LabeledContent("YODAS v3 training data", value: "CC BY 3.0")
                Button("Show Licences…") { showsLicences = true }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showsLicences) {
            VStack(alignment: .trailing, spacing: 0) {
                ScrollView {
                    Text(notices).font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }
                Divider()
                Button("Done") { showsLicences = false }.keyboardShortcut(.defaultAction).padding(16)
            }
            .frame(width: 480, height: 400)
        }
    }
}
