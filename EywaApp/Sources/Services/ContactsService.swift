import Contacts
import Foundation
import Observation

struct ContactEntry: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let phoneNumberDisplay: String
    let normalizedPhone: String
    let label: String?
    let thumbnailData: Data?
}

enum ChatRecipient: Identifiable, Hashable, Sendable {
    case phone(displayName: String?, displayPhone: String, normalizedPhone: String, avatarData: Data?)
    case matrixID(String)

    var id: String {
        switch self {
        case .phone(_, _, let normalized, _):
            return "phone:\(normalized)"
        case .matrixID(let mxid):
            return "mxid:\(mxid.lowercased())"
        }
    }

    var title: String {
        switch self {
        case .phone(let name, let displayPhone, _, _):
            if let name, !name.isEmpty {
                return name
            }
            return displayPhone
        case .matrixID(let mxid):
            return mxid
        }
    }

    var subtitle: String? {
        switch self {
        case .phone(let name, let displayPhone, _, _):
            return (name?.isEmpty == false) ? displayPhone : "WhatsApp"
        case .matrixID:
            return "Matrix"
        }
    }

    var avatarData: Data? {
        switch self {
        case .phone(_, _, _, let data):
            return data
        case .matrixID:
            return nil
        }
    }

    var normalizedPhone: String? {
        switch self {
        case .phone(_, _, let normalized, _):
            return normalized
        case .matrixID:
            return nil
        }
    }

    /// Expected `mautrix-whatsapp` ghost MXID on `eywa.chat` (e.g. `@whatsapp_491761234567:eywa.chat`).
    var whatsappGhostMXID: String? {
        guard case .phone(_, _, let normalized, _) = self else { return nil }
        let digits = normalized.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        return "@whatsapp_\(digits):\(EywaGuardPolicy.defaultServerDisplay)"
    }
}

enum PhoneNumberNormalizer {
    /// Normalizes a phone number string into E.164-like format (e.g. `+4917612345678`).
    /// Returns `nil` if the string does not look like a valid phone number.
    nonisolated static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Reject Matrix IDs or email-like strings immediately
        if trimmed.contains("@") || trimmed.contains(":") {
            return nil
        }
        // Reject strings containing letters
        if trimmed.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) {
            return nil
        }

        let cleaned = trimmed.filter { $0.isNumber || $0 == "+" }
        guard !cleaned.isEmpty else { return nil }

        let result: String
        if cleaned.hasPrefix("+") {
            let digits = cleaned.dropFirst().filter(\.isNumber)
            result = "+\(digits)"
        } else if cleaned.hasPrefix("00") {
            let digits = cleaned.dropFirst(2).filter(\.isNumber)
            result = "+\(digits)"
        } else if cleaned.hasPrefix("0") {
            let digits = cleaned.dropFirst().filter(\.isNumber)
            result = "\(defaultCountryDialCode())\(digits)"
        } else {
            let digits = cleaned.filter(\.isNumber)
            result = "+\(digits)"
        }

        let digitCount = result.filter(\.isNumber).count
        guard digitCount >= 6, digitCount <= 15 else { return nil }
        return result
    }

    nonisolated static func isMatrixID(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("@"), trimmed.contains(":"), !trimmed.contains(" ") else {
            return false
        }
        let parts = trimmed.dropFirst().split(separator: ":", maxSplits: 1)
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty
    }

    nonisolated static func defaultCountryDialCode() -> String {
        switch Locale.current.region?.identifier.uppercased() {
        case "AT": return "+43"
        case "CH": return "+41"
        case "US", "CA": return "+1"
        case "GB": return "+44"
        case "FR": return "+33"
        case "IT": return "+39"
        case "ES": return "+34"
        case "NL": return "+31"
        default: return "+49"
        }
    }
}

@Observable
final class ContactsService {
    var authorizationStatus: CNAuthorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
    var contacts: [ContactEntry] = []
    var isLoading: Bool = false
    var hasLoaded: Bool = false

    func requestAccessAndLoadIfNeeded() async {
        let current = CNContactStore.authorizationStatus(for: .contacts)
        authorizationStatus = current

        switch current {
        case .notDetermined:
            let store = CNContactStore()
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            authorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
            if granted {
                await loadContacts()
            }
        case .authorized:
            if !hasLoaded {
                await loadContacts()
            }
        #if os(iOS)
        case .limited:
            if !hasLoaded {
                await loadContacts()
            }
        #endif
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    func loadContacts() async {
        guard !isLoading else { return }
        isLoading = true
        defer {
            isLoading = false
            hasLoaded = true
        }

        let loaded = await Task.detached(priority: .userInitiated) {
            Self.fetchContactsSynchronously()
        }.value

        contacts = loaded
    }

    func search(query: String, excluding normalizedPhones: Set<String> = []) -> [ContactEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let queryDigits = trimmed.filter(\.isNumber)
        let matches = contacts.filter { entry in
            guard !normalizedPhones.contains(entry.normalizedPhone) else { return false }
            if entry.displayName.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            if !queryDigits.isEmpty {
                let entryDigits = entry.normalizedPhone.filter(\.isNumber)
                let displayDigits = entry.phoneNumberDisplay.filter(\.isNumber)
                if entryDigits.contains(queryDigits) || displayDigits.contains(queryDigits) {
                    return true
                }
            }
            return false
        }

        return Array(matches.prefix(10))
    }

    var isAccessDenied: Bool {
        authorizationStatus == .denied || authorizationStatus == .restricted
    }

    private nonisolated static func fetchContactsSynchronously() -> [ContactEntry] {
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactThumbnailImageDataKey as CNKeyDescriptor,
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        request.sortOrder = .givenName

        var entries: [ContactEntry] = []
        var seenIDs: Set<String> = []

        do {
            try store.enumerateContacts(with: request) { contact, _ in
                let fullName = [contact.givenName, contact.familyName]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")

                let name: String
                if !fullName.isEmpty {
                    name = fullName
                } else if !contact.nickname.isEmpty {
                    name = contact.nickname
                } else if !contact.organizationName.isEmpty {
                    name = contact.organizationName
                } else {
                    name = ""
                }

                for phone in contact.phoneNumbers {
                    let rawValue = phone.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let normalized = PhoneNumberNormalizer.normalize(rawValue) else { continue }
                    let entryID = "\(contact.identifier)-\(normalized)"
                    guard seenIDs.insert(entryID).inserted else { continue }

                    let localizedLabel = phone.label.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) }
                    entries.append(
                        ContactEntry(
                            id: entryID,
                            displayName: name.isEmpty ? rawValue : name,
                            phoneNumberDisplay: rawValue,
                            normalizedPhone: normalized,
                            label: localizedLabel,
                            thumbnailData: contact.thumbnailImageData
                        )
                    )
                }
            }
        } catch {
            return []
        }

        entries.sort {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        return entries
    }
}
