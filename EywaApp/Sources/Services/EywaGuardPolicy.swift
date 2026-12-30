import Foundation

/// Policy & heuristics tailored to `eywa.chat`:
/// - `Eywa Child Safety Observer` runs as an additional device on child accounts.
/// - `mautrix-whatsapp` runs with End-to-Bridge-Encryption (`@whatsapp_*:eywa.chat` encrypted by `@whatsappbot:eywa.chat`).
enum EywaGuardPolicy {
    static let defaultServerDisplay = "eywa.chat"
    static let defaultHomeserverURL = "https://matrix.eywa.chat"
    static let observerDisplayName = "Eywa Child Safety Observer"
    static let whatsappBotUserID = "@whatsappbot:eywa.chat"

    static func isWhatsAppBridgeSender(_ userID: String) -> Bool {
        userID.hasPrefix("@whatsapp_") && userID.hasSuffix(":eywa.chat")
    }

    static func isEywaAccount(_ userID: String) -> Bool {
        userID.hasSuffix(":eywa.chat")
    }

    static func isObserverDevice(displayName: String?) -> Bool {
        displayName == observerDisplayName
    }

    /// Normalizes a user-supplied homeserver string (e.g. `eywa.chat` or `matrix.eywa.chat` or full URL).
    static func normalizeHomeserverInput(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.caseInsensitiveCompare(defaultServerDisplay) == .orderedSame {
            return defaultHomeserverURL
        }
        if trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") {
            return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return "https://\(trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
    }

    /// Normalizes a username: accepts either a bare localpart (`kind_max_ab12`) or full MXID (`@kind_max_ab12:eywa.chat`).
    static func normalizeUsername(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Evaluates whether an event shield should be shown to the user.
    /// In relaxed (default Eywa) mode, expected `mautrix-whatsapp` bridge `MismatchedSender` shields
    /// are suppressed, while real warnings (unknown devices, non-bridge mismatches, UTD) remain visible.
    static func evaluateShield(
        rawKind: RawShieldKind,
        senderID: String,
        strictSecurityMode: Bool
    ) -> EywaShieldStatus {
        switch rawKind {
        case .none:
            return .none
        case .mismatchedSender:
            if !strictSecurityMode && isWhatsAppBridgeSender(senderID) {
                return .none
            }
            return .warning(
                title: "Absender-Gerät stimmt nicht überein",
                detail: "Das verschlüsselnde Gerät gehört nicht zum angegebenen Absender."
            )
        case .unverifiedIdentity:
            if !strictSecurityMode && (isWhatsAppBridgeSender(senderID) || senderID == whatsappBotUserID) {
                return .none
            }
            if !strictSecurityMode && isEywaAccount(senderID) {
                return .none
            }
            return .info(
                title: "Unverifiziertes Gerät",
                detail: "Diese Nachricht wurde von einem nicht verifizierten Gerät gesendet."
            )
        case .sentInClear:
            return .warning(
                title: "Unverschlüsselt gesendet",
                detail: "Diese Nachricht wurde unverschlüsselt in einem verschlüsselten Raum empfangen."
            )
        case .authenticityNotGuaranteed:
            if !strictSecurityMode && isWhatsAppBridgeSender(senderID) {
                return .none
            }
            return .info(
                title: "Echtheit nicht bestätigt",
                detail: "Die Signatur dieser Nachricht konnte nicht vollständig geprüft werden."
            )
        case .unableToDecrypt:
            return .unableToDecrypt(
                detail: "Nachricht konnte nicht entschlüsselt werden. Falls WhatsApp vor der ersten Anmeldung gekoppelt wurde, hilft ein erneutes Koppeln im Eywa-Dashboard."
            )
        case .other(let message):
            return .info(title: "Sicherheitshinweis", detail: message)
        }
    }
}

enum RawShieldKind: Sendable, Equatable {
    case none
    case mismatchedSender
    case unverifiedIdentity
    case sentInClear
    case authenticityNotGuaranteed
    case unableToDecrypt
    case other(String)
}

enum EywaShieldStatus: Sendable, Equatable, Hashable {
    case none
    case info(title: String, detail: String)
    case warning(title: String, detail: String)
    case unableToDecrypt(detail: String)

    var isVisible: Bool {
        if case .none = self { return false }
        return true
    }
}
