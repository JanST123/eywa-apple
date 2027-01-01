import CoreImage
import Foundation

struct EywaLoginLink: Sendable, Equatable {
    let homeserver: String
    let username: String
    let password: String?
    let loginToken: String?

    /// Parses `eywa://login?user=kind_...&hs=eywa.chat` (plus optional `password` or `token`).
    static func parse(_ url: URL) -> EywaLoginLink? {
        guard url.scheme?.lowercased() == "eywa",
              url.host?.lowercased() == "login" || url.path.lowercased().contains("login"),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            return nil
        }

        let items = components.queryItems ?? []
        func value(_ names: String...) -> String? {
            for name in names {
                if let val = items.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.value,
                   !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    return val.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            return nil
        }

        guard let username = value("user", "username", "mxid") else { return nil }
        let homeserver = value("hs", "homeserver", "server") ?? EywaGuardPolicy.defaultServerDisplay
        let password = value("password", "pass", "pw")
        let token = value("token", "login_token")

        return EywaLoginLink(
            homeserver: homeserver,
            username: username,
            password: password,
            loginToken: token
        )
    }

    static func parse(string: String) -> EywaLoginLink? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return nil }
        return parse(url)
    }
}

enum QRImageDecoder {
    /// Extracts the first QR code payload from an image file using CoreImage.
    static func decodePayload(from imageURL: URL) -> String? {
        let didAccess = imageURL.startAccessingSecurityScopedResource()
        defer { if didAccess { imageURL.stopAccessingSecurityScopedResource() } }
        guard let ciImage = CIImage(contentsOf: imageURL) else { return nil }
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let features = detector?.features(in: ciImage) as? [CIQRCodeFeature] ?? []
        return features.compactMap(\.messageString).first
    }
}
