import SwiftUI

struct SettingsView: View {
    let userID: String
    let deviceID: String
    let homeserverURL: String
    @Binding var strictSecurityMode: Bool
    @Binding var showBridgeRoomAsChat: Bool
    let hasBridgeRoom: Bool
    let bridgeLogEntries: [BridgeLogEntry]
    let isLoadingBridgeLog: Bool
    let onLoadBridgeLog: () -> Void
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

                Section {
                    NavigationLink {
                        BridgeLogView(
                            hasBridgeRoom: hasBridgeRoom,
                            entries: bridgeLogEntries,
                            isLoading: isLoadingBridgeLog,
                            onRefresh: onLoadBridgeLog
                        )
                    } label: {
                        Label("Bridge-Log anzeigen", systemImage: "doc.text.magnifyingglass")
                    }

                    Toggle("WhatsApp Bridge als Chat anzeigen (Experten)", isOn: $showBridgeRoomAsChat)
                } header: {
                    Text("WhatsApp Bridge")
                } footer: {
                    Text("Meldungen der WhatsApp Bridge werden standardmäßig nicht als Chat, sondern hier im Log angezeigt. Aktiviere die Experten-Option, um den Bridge-Chat in der Chatliste einzublenden.")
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
        .frame(minWidth: 460, minHeight: 460)
        #endif
    }
}

private struct BridgeLogView: View {
    let hasBridgeRoom: Bool
    let entries: [BridgeLogEntry]
    let isLoading: Bool
    let onRefresh: () -> Void

    var body: some View {
        Group {
            if !hasBridgeRoom {
                ContentUnavailableView(
                    "Kein Bridge-Log vorhanden",
                    systemImage: "doc.text",
                    description: Text("Sobald die WhatsApp Bridge Meldungen sendet, erscheinen sie hier.")
                )
            } else if isLoading && entries.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Bridge-Log wird geladen…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                ContentUnavailableView(
                    "Keine Einträge",
                    systemImage: "checkmark.circle",
                    description: Text("Es liegen aktuell keine Meldungen der WhatsApp Bridge vor.")
                )
            } else {
                List(entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.senderName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(entry.isOwn ? EywaTheme.pink : .secondary)
                            Spacer()
                            Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        Text(entry.message)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle("WhatsApp Bridge-Log")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading || !hasBridgeRoom)
                .help("Aktualisieren")
            }
        }
        .task {
            onRefresh()
        }
    }
}
