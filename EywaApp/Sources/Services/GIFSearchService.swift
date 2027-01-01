import Foundation

struct GIFSearchResult: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    let title: String
    let previewURL: URL
    let mediaURL: URL
    let isMP4: Bool
    let width: Int
    let height: Int
}

/// Kid-safe (`rating=g`) Giphy search client using the bundled `GiphyAPIKey` from `Info.plist`
/// (configured at build time via gitignored `LocalSigning/override.yml`).
final class GIFSearchService: Sendable {
    static var bundledAPIKey: String {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "GiphyAPIKey") as? String else {
            return ""
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("$(") else { return "" }
        return trimmed
    }

    enum SearchError: LocalizedError {
        case missingAPIKey
        case invalidURL
        case httpError(Int)

        var errorDescription: String? {
            switch self {
            case .missingAPIKey:
                return "Für diesen Build wurde kein Giphy-API-Key hinterlegt (LocalSigning/override.yml → GIPHY_API_KEY)."
            case .invalidURL:
                return "Ungültige Suchanfrage."
            case .httpError(let code):
                return "GIF-Suche fehlgeschlagen (HTTP \(code))."
            }
        }
    }

    func search(query: String, limit: Int = 24) async throws -> [GIFSearchResult] {
        let key = Self.bundledAPIKey
        guard !key.isEmpty else {
            throw SearchError.missingAPIKey
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var components = URLComponents(
            string: trimmed.isEmpty
                ? "https://api.giphy.com/v1/gifs/trending"
                : "https://api.giphy.com/v1/gifs/search"
        )
        var items = [
            URLQueryItem(name: "api_key", value: key),
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "rating", value: "g"), // Strict kid-safe G rating
            URLQueryItem(name: "lang", value: "de"),
        ]
        if !trimmed.isEmpty {
            items.append(URLQueryItem(name: "q", value: trimmed))
        }
        components?.queryItems = items
        guard let url = components?.url else { throw SearchError.invalidURL }

        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SearchError.httpError(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(GiphyResponse.self, from: data)
        return decoded.data.compactMap { item in
            let previewStr = item.images.fixed_width_small?.url ?? item.images.fixed_width?.url
            let mp4Str = item.images.downsized_small?.mp4 ?? item.images.original?.mp4
            let gifStr = item.images.downsized?.url ?? item.images.original?.url
            guard let previewURL = previewStr.flatMap(URL.init(string:)) else { return nil }
            let isMP4 = mp4Str != nil
            guard let mediaURL = (mp4Str ?? gifStr).flatMap(URL.init(string:)) else { return nil }
            let w = Int(item.images.fixed_width?.width ?? "320") ?? 320
            let h = Int(item.images.fixed_width?.height ?? "240") ?? 240
            return GIFSearchResult(
                id: item.id,
                title: item.title.isEmpty ? "GIF" : item.title,
                previewURL: previewURL,
                mediaURL: mediaURL,
                isMP4: isMP4,
                width: w,
                height: h
            )
        }
    }

    func downloadMedia(from url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SearchError.httpError(http.statusCode)
        }
        return data
    }
}

private nonisolated struct GiphyResponse: Decodable {
    let data: [GiphyItem]
}

private nonisolated struct GiphyItem: Decodable {
    let id: String
    let title: String
    let images: GiphyImages
}

private nonisolated struct GiphyImages: Decodable {
    let fixed_width_small: GiphyAsset?
    let fixed_width: GiphyAsset?
    let downsized: GiphyAsset?
    let downsized_small: GiphyAsset?
    let original: GiphyAsset?
}

private nonisolated struct GiphyAsset: Decodable {
    let url: String?
    let mp4: String?
    let width: String?
    let height: String?
}
