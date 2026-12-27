import Foundation
import SwiftData

/// On-device podcast directory search powered by Apple's public iTunes Search API
/// (zero API keys, zero backend required).
public final class PodcastDirectoryService {
    public static let shared = PodcastDirectoryService()

    private struct ITunesSearchResponse: Decodable {
        let results: [ITunesPodcast]
    }

    public struct ITunesPodcast: Decodable {
        public let collectionId: Int?
        public let collectionName: String?
        public let trackName: String?
        public let artistName: String?
        public let feedUrl: String?
        public let artworkUrl600: String?
        public let artworkUrl100: String?
        public let collectionViewUrl: String?
        public let trackCount: Int?
        public let primaryGenreName: String?
    }

    private init() {}

    public func search(query: String, subscribedFeedUrls: Set<String> = []) async throws -> [APISearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/search?media=podcast&entity=podcast&limit=25&term=\(encoded)") else {
            return []
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
        let normSubs = Set(subscribedFeedUrls.map { PodcastItem.normalizeFeedUrl($0) })

        return decoded.results.compactMap { item -> APISearchResult? in
            guard let feed = item.feedUrl, !feed.isEmpty else { return nil }
            let isSub = normSubs.contains(PodcastItem.normalizeFeedUrl(feed))
            return APISearchResult(
                id: item.collectionId,
                title: item.collectionName ?? item.trackName ?? "Podcast",
                feed_url: feed,
                description: item.primaryGenreName,
                artwork_url: item.artworkUrl600 ?? item.artworkUrl100,
                author: item.artistName,
                episode_count: item.trackCount,
                subscribed: isSub
            )
        }
    }

    public func lookupApplePodcastUrl(title: String?, feedUrl: String?) async -> (itunesId: String?, appleUrl: String?) {
        let term = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty,
              let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/search?media=podcast&entity=podcast&limit=5&term=\(encoded)") else {
            return (nil, nil)
        }

        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let decoded = try? JSONDecoder().decode(ITunesSearchResponse.self, from: data) else {
            return (nil, nil)
        }

        let targetNorm = feedUrl.map { PodcastItem.normalizeFeedUrl($0) }
        let matched = decoded.results.first { res in
            if let targetNorm, let f = res.feedUrl, PodcastItem.normalizeFeedUrl(f) == targetNorm {
                return true
            }
            return false
        } ?? decoded.results.first

        guard let found = matched else { return (nil, nil) }
        let idStr = found.collectionId.map(String.init)
        return (idStr, found.collectionViewUrl)
    }
}
