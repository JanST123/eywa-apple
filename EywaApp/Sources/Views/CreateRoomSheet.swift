import SwiftUI

struct CreateRoomSheet: View {
    let onCreate: (_ name: String, _ topic: String?, _ isDirect: Bool, _ isEncrypted: Bool, _ invites: [String]) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var topic: String = ""
    @State private var inviteInput: String = ""
    @State private var isDirect: Bool = false
    @State private var isEncrypted: Bool = true

    private var parsedInvites: [String] {
        inviteInput
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !parsedInvites.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Chat") {
                    TextField("Name (z. B. Familie)", text: $name)
                    TextField("Thema (optional)", text: $topic)
                    Toggle("Direktnachricht (DM)", isOn: $isDirect)
                    Toggle("Ende-zu-Ende verschlüsselt", isOn: $isEncrypted)
                }

                Section {
                    TextField("@benutzer:eywa.chat", text: $inviteInput)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                } header: {
                    Text("Mitglieder einladen (optional)")
                } footer: {
                    Text("Mehrere Matrix-IDs mit Komma oder Leerzeichen trennen.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Neuer Chat")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Erstellen") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
                        onCreate(
                            cleanName,
                            cleanTopic.isEmpty ? nil : cleanTopic,
                            isDirect,
                            isEncrypted,
                            parsedInvites
                        )
                        dismiss()
                    }
                    .disabled(!canCreate)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 340)
        #endif
    }
}
