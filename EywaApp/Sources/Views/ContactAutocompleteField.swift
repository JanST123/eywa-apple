import SwiftUI

struct ContactAutocompleteField: View {
    @Binding var query: String
    let placeholder: String
    let contactsService: ContactsService
    var excludedNormalizedPhones: Set<String> = []
    var excludedMatrixIDs: Set<String> = []
    let onSelectRecipient: (ChatRecipient) -> Void

    private var matchingContacts: [ContactEntry] {
        contactsService.search(query: query, excluding: excludedNormalizedPhones)
    }

    private var directPhoneCandidate: String? {
        guard let normalized = PhoneNumberNormalizer.normalize(query) else { return nil }
        guard !excludedNormalizedPhones.contains(normalized) else { return nil }
        // Don't duplicate if the exact same normalized number is already in the contact suggestions
        if matchingContacts.contains(where: { $0.normalizedPhone == normalized }) {
            return nil
        }
        return normalized
    }

    private var directMatrixIDCandidate: String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PhoneNumberNormalizer.isMatrixID(trimmed) else { return nil }
        guard !excludedMatrixIDs.contains(trimmed.lowercased()) else { return nil }
        return trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField(placeholder, text: $query)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit {
                        selectBestCandidate()
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if contactsService.isAccessDenied {
                Label(
                    "Kein Zugriff auf Kontakte – du kannst Telefonnummern trotzdem direkt eingeben.",
                    systemImage: "person.crop.circle.badge.exclamationmark"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if !matchingContacts.isEmpty || directPhoneCandidate != nil || directMatrixIDCandidate != nil {
                Divider()

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(matchingContacts) { entry in
                        Button {
                            onSelectRecipient(
                                .phone(
                                    displayName: entry.displayName,
                                    displayPhone: entry.phoneNumberDisplay,
                                    normalizedPhone: entry.normalizedPhone,
                                    avatarData: entry.thumbnailData
                                )
                            )
                        } label: {
                            HStack(spacing: 10) {
                                AvatarView(
                                    title: entry.displayName,
                                    imageData: entry.thumbnailData,
                                    size: 32
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.displayName)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(entry.phoneNumberDisplay)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if let label = entry.label, !label.isEmpty {
                                            Text("· \(label)")
                                                .font(.caption)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                                Spacer()
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(EywaTheme.pink)
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if let normalized = directPhoneCandidate {
                        Button {
                            let rawDisplay = query.trimmingCharacters(in: .whitespacesAndNewlines)
                            onSelectRecipient(
                                .phone(
                                    displayName: nil,
                                    displayPhone: rawDisplay,
                                    normalizedPhone: normalized,
                                    avatarData: nil
                                )
                            )
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "phone.badge.plus")
                                    .font(.title3)
                                    .foregroundStyle(EywaTheme.pink)
                                    .frame(width: 32, height: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(normalized)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("Über WhatsApp starten")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(EywaTheme.pink)
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if let mxid = directMatrixIDCandidate {
                        Button {
                            onSelectRecipient(.matrixID(mxid))
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "at.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(EywaTheme.pink)
                                    .frame(width: 32, height: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(mxid)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("Matrix-Konto hinzufügen")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(EywaTheme.pink)
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .task {
            await contactsService.requestAccessAndLoadIfNeeded()
        }
    }

    private func selectBestCandidate() {
        if let first = matchingContacts.first {
            onSelectRecipient(
                .phone(
                    displayName: first.displayName,
                    displayPhone: first.phoneNumberDisplay,
                    normalizedPhone: first.normalizedPhone,
                    avatarData: first.thumbnailData
                )
            )
        } else if let normalized = directPhoneCandidate {
            let rawDisplay = query.trimmingCharacters(in: .whitespacesAndNewlines)
            onSelectRecipient(
                .phone(
                    displayName: nil,
                    displayPhone: rawDisplay,
                    normalizedPhone: normalized,
                    avatarData: nil
                )
            )
        } else if let mxid = directMatrixIDCandidate {
            onSelectRecipient(.matrixID(mxid))
        }
    }
}
