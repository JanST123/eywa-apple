import SwiftUI

struct SettingsView: View {
    let userID: String
    let deviceID: String
    let homeserverURL: String
    @Binding var strictSecurityMode: Bool
    let onSignOut: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var gifProvider: GIFProvider = GIFSearchService.currentProvider
    @State private var gifAPIKey: String = GIFSearchService.apiKey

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
                    Picker("Anbieter", selection: $gifProvider) {
                        ForEach(GIFProvider.allCases) { provider in
                            Text(provider.rawValue).tag(provider)
                        }
                    }
                    .onChange(of: gifProvider) { _, newValue in
                        GIFSearchService.currentProvider = newValue
                    }

                    SecureField("API-Key (optional)", text: $gifAPIKey)
                        .onChange(of: gifAPIKey) { _, newValue in
                            GIFSearchService.apiKey = newValue
                        }
                } header: {
                    Text("GIF-Suche (kinderfreundlich)")
                } footer: {
                    Text("Sucht immer mit strengem Kinder-Filter (G-Rating / High). Kostenlose Keys gibt es bei Giphy oder Tenor.")
                }

                Section {
                    HStack(spacing: 12) {
                        EywaLogoView(size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Geschützt durch eywa!")
                                .font(.headline)
                            Text("Eltern erhalten nur Warnungen bei Gefahren und sehen keine Chatverläufe.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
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
