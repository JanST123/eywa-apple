import Foundation

enum GIFProvider: String, CaseIterable, Identifiable, Sendable {
    case giphy = "Giphy"
    case tenor = "Tenor"

    var id: String { rawValue }
}

struct GIFSearchResult: Identifiable, Sendable, Equatable, Hashable {
    let id: String
    let title: String
    let previewURL: URL
    let mediaURL: URL
    let isMP4: Bool
    let width: Int
    let height: Int
}

/// Kid-safe (`rating=g` / `contentfilter=high`) GIF search client supporting Giphy and Tenor.
final class GIFSearchService: Sendable {
    static let providerKey = "eywa.gif.provider"
    static let apiKeyKey = "eywa.gif.apiKey"

    static var currentProvider: GIFProvider {
        get {
            let raw = UserDefaults.standard.string(forKey: providerKey) ?? GIFProvider.giphy.rawValue
            return GIFProvider(rawValue: raw) ?? .giphy
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: providerKey)
        }
    }

    static var apiKey: String {
        get {
            UserDefaults.standard.string(forKey: apiKeyKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: apiKeyKey)
        }
    }

    enum SearchError: LocalizedError {
        case missingAPIKey(GIFProvider)
        case invalidURL
        case httpError(Int)

        var errorDescription: String? {
            switch self {
            case .missingAPIKey(let provider):
                return "Bitte hinterlege in den Einstellungen einen kostenlosen \(provider.rawValue)-API-Key für die GIF-Suche."
            case .invalidURL:
                return "Ungültige Suchanfrage."
            case .httpError(let code):
                return "GIF-Suche fehlgeschlagen (HTTP \(code))."
            }
        }
    }

    func search(query: String, limit: Int = 24) async throws -> [GIFSearchResult] {
        let provider = Self.currentProvider
        let key = Self.apiKey
        guard !key.isEmpty else {
            throw SearchError.missingAPIKey(provider)
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch provider {
        case .giphy:
            return try await searchGiphy(query: trimmed, apiKey: key, limit: limit)
        case .tenor:
            return try await searchTenor(query: trimmed, apiKey: key, limit: limit)
        }
    }

    func downloadMedia(from url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SearchError.httpError(http.statusCode)
        }
        return data
    }

    private func searchGiphy(query: String, apiKey: String, limit: Int) async throws -> [GIFSearchResult] {
        var components = URLComponents(
            string: query.isEmpty
                ? "https://api.giphy.com/v1/gifs/trending"
                : "https://api.giphy.com/v1/gifs/search"
        )
        var items = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "rating", value: "g"), // Strict kid-safe G rating
            URLQueryItem(name: "lang", value: "de"),
        ]
        if !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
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

    private func searchTenor(query: String, apiKey: String, limit: Int) async throws -> [GIFSearchResult] {
        var components = URLComponents(
            string: query.isEmpty
                ? "https://tenor.googleapis.com/v2/featured"
                : "https://tenor.googleapis.com/v2/search"
        )
        var items = [
            URLQueryItem(name: "key", value: apiKey),
            URLQueryItem(name: "client_key", value: "eywa-apple"),
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "contentfilter", value: "high"), // Strict kid-safe filter
            URLQueryItem(name: "locale", value: "de_DE"),
            URLQueryItem(name: "media_filter", value: "tinygif,mp4,gif"),
        ]
        if !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        components?.queryItems = items
        guard let url = components?.url else { throw SearchError.invalidURL }

        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SearchError.httpError(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(TenorResponse.self, from: data)
        return decoded.results.compactMap { item in
            let preview = item.media_formats["tinygif"] ?? item.media_formats["gif"]
            let mp4 = item.media_formats["mp4"]
            let gif = item.media_formats["gif"]
            guard let previewURL = preview.flatMap({ URL(string: $0.url) }) else { return nil }
            let chosen = mp4 ?? gif
            guard let mediaURL = chosen.flatMap({ URL(string: $0.url) }) else { return nil }
            let dims = chosen?.dims ?? [320, 240]
            return GIFSearchResult(
                id: item.id,
                title: item.content_description.isEmpty ? "GIF" : item.content_description,
                previewURL: previewURL,
                mediaURL: mediaURL,
                isMP4: mp4 != nil,
                width: dims.first ?? 320,
                height: dims.count > 1 ? dims[1] : 240
            )
        }
    }
}

// MARK: - API Response Models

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

private nonisolated struct TenorResponse: Decodable {
    let results: [TenorItem]
}

private nonisolated struct TenorItem: Decodable {
    let id: String
    let content_description: String
    let media_formats: [String: TenorFormat]
}

private nonisolated struct TenorFormat: Decodable {
    let url: String
    let dims: [Int]?
}
