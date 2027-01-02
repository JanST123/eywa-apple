import SwiftUI

struct CreateRoomSheet: View {
    let contactsService: ContactsService
    let onStartDirectChat: (ChatRecipient) -> Void
    let onCreateGroup: (_ name: String, _ recipients: [ChatRecipient]) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var isGroup: Bool = false
    @State private var groupName: String = ""
    @State private var searchQuery: String = ""
    @State private var selectedDirectRecipient: ChatRecipient?
    @State private var selectedGroupRecipients: [ChatRecipient] = []

    private var excludedPhones: Set<String> {
        if isGroup {
            return Set(selectedGroupRecipients.compactMap(\.normalizedPhone))
        } else if let phone = selectedDirectRecipient?.normalizedPhone {
            return [phone]
        }
        return []
    }

    private var excludedMatrixIDs: Set<String> {
        if isGroup {
            return Set(selectedGroupRecipients.compactMap {
                if case .matrixID(let id) = $0 { return id.lowercased() }
                return nil
            })
        } else if case .matrixID(let id) = selectedDirectRecipient {
            return [id.lowercased()]
        }
        return []
    }

    private var typedRecipientFallback: ChatRecipient? {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let normalized = PhoneNumberNormalizer.normalize(trimmed) {
            return .phone(displayName: nil, displayPhone: trimmed, normalizedPhone: normalized, avatarData: nil)
        }
        if PhoneNumberNormalizer.isMatrixID(trimmed) {
            return .matrixID(trimmed)
        }
        return nil
    }

    private var effectiveDirectRecipient: ChatRecipient? {
        selectedDirectRecipient ?? typedRecipientFallback
    }

    private var canSubmit: Bool {
        if isGroup {
            let hasName = !groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasMembers = !selectedGroupRecipients.isEmpty || typedRecipientFallback != nil
            return hasName && hasMembers
        } else {
            return effectiveDirectRecipient != nil
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Gruppe erstellen", isOn: $isGroup.animation(.easeInOut(duration: 0.2)))
                }

                if isGroup {
                    Section("Gruppenname") {
                        TextField("z. B. Familie oder Klasse 5b", text: $groupName)
                    }
                }

                Section {
                    if isGroup {
                        if !selectedGroupRecipients.isEmpty {
                            ForEach(selectedGroupRecipients) { recipient in
                                selectedRecipientRow(recipient) {
                                    selectedGroupRecipients.removeAll { $0.id == recipient.id }
                                }
                            }
                        }

                        ContactAutocompleteField(
                            query: $searchQuery,
                            placeholder: "Kontakt oder Telefonnummer hinzufügen",
                            contactsService: contactsService,
                            excludedNormalizedPhones: excludedPhones,
                            excludedMatrixIDs: excludedMatrixIDs
                        ) { recipient in
                            if !selectedGroupRecipients.contains(where: { $0.id == recipient.id }) {
                                selectedGroupRecipients.append(recipient)
                            }
                            searchQuery = ""
                        }
                    } else {
                        if let recipient = selectedDirectRecipient {
                            selectedRecipientRow(recipient) {
                                selectedDirectRecipient = nil
                            }
                        } else {
                            ContactAutocompleteField(
                                query: $searchQuery,
                                placeholder: "Name oder Telefonnummer eingeben",
                                contactsService: contactsService,
                                excludedNormalizedPhones: excludedPhones,
                                excludedMatrixIDs: excludedMatrixIDs
                            ) { recipient in
                                selectedDirectRecipient = recipient
                                searchQuery = ""
                            }
                        }
                    }
                } header: {
                    Text(isGroup ? "Teilnehmer" : "Kontakt")
                } footer: {
                    Text(
                        isGroup
                            ? "Suche Kontakte aus deinem Adressbuch oder gib Telefonnummern (z. B. +49…) direkt ein."
                            : "Suche einen Kontakt aus deinem Adressbuch oder gib eine Telefonnummer ein, um einen WhatsApp-Chat zu starten."
                    )
                }

                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(EywaTheme.pink)
                        Text("Alle Chats sind automatisch Ende-zu-Ende verschlüsselt.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isGroup ? "Neue Gruppe" : "Neuer Chat")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isGroup ? "Erstellen" : "Starten") {
                        submit()
                    }
                    .disabled(!canSubmit)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 420)
        #endif
    }

    private func selectedRecipientRow(_ recipient: ChatRecipient, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            AvatarView(title: recipient.title, imageData: recipient.avatarData, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(recipient.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if let subtitle = recipient.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Entfernen")
        }
    }

    private func submit() {
        if isGroup {
            var members = selectedGroupRecipients
            if let fallback = typedRecipientFallback,
               !members.contains(where: { $0.id == fallback.id })
            {
                members.append(fallback)
            }
            let cleanName = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty, !members.isEmpty else { return }
            onCreateGroup(cleanName, members)
            dismiss()
        } else {
            guard let recipient = effectiveDirectRecipient else { return }
            onStartDirectChat(recipient)
            dismiss()
        }
    }
}
