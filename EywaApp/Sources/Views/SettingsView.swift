import SwiftUI

struct SettingsView: View {
    let userID: String
    let deviceID: String
    let homeserverURL: String
    @Binding var strictSecurityMode: Bool
    let onSignOut: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Konto") {
                    LabeledContent("Benutzer-ID", value: userID)
                    LabeledContent("Geräte-ID", value: deviceID)
                    LabeledContent("Homeserver", value: homeserverURL)
                }

                Section {
                    Toggle("Strenger Sicherheitsmodus", isOn: $strictSecurityMode)
                } header: {
                    Text("Verschlüsselung & Eywa Guard")
                } footer: {
                    Text("Standardmäßig blendet Eywa! erwartete Hinweise der WhatsApp-Bridge (@whatsappbot:eywa.chat) und des Eywa Child Safety Observer aus. Echte Sicherheitswarnungen bleiben immer sichtbar.")
                }

                Section("Benachrichtigungen (APNs)") {
                    let push = PushNotificationManager.shared
                    LabeledContent("Push-Gateway", value: "push.eywa.chat")
                    LabeledContent("App-ID", value: SharedAppConfig.pushAppID)
                    LabeledContent(
                        "APNs-Token",
                        value: push.pushTokenBase64 != nil ? "Empfangen" : "Ausstehend"
                    )
                    LabeledContent(
                        "Matrix-Pusher",
                        value: push.isPusherRegisteredOnServer ? "Aktiv" : "Nicht registriert"
                    )
                    if let error = push.lastRegistrationError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Button("Push neu registrieren") {
                        push.requestAuthorizationAndRegister()
                    }
                }

                Section {
                    HStack(spacing: 12) {
                        EywaLogoView(size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Eywa! – powered by Matrix")
                                .font(.headline)
                            Text("Eltern erhalten nur Warnungen bei Gefahren und sehen keine Chatverläufe.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    LabeledContent("Version", value: EywaLinks.versionString)

                    Link(destination: EywaLinks.website) {
                        Label("eywa.chat öffnen", systemImage: "globe")
                    }

                    Link(destination: EywaLinks.github) {
                        Label("GitHub Repository (Open Source)", systemImage: "chevron.left.forwardslash.chevron.right")
                    }

                    Link(destination: EywaLinks.feedbackEmail) {
                        Label("Feedback senden (ey@eywa.chat)", systemImage: "envelope")
                    }
                } header: {
                    Text("Über Eywa!")
                } footer: {
                    Text("Basiert auf matrix-rust-sdk (Apache-2.0) · Powered by coffee ☕")
                }

                Section {
                    Button(role: .destructive) {
                        dismiss()
                        onSignOut()
                    } label: {
                        Label("Abmelden", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Einstellungen")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 380)
        #endif
    }
}
