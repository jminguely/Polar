import Foundation

/// Resolves cross-platform podcast & episode share links completely on-device (no server needed).
public enum LocalShareService {
    public static func resolveLinks(for target: ShareTarget) async -> APIShareLinksResponse {
        var links: [APIShareLinkItem] = []
        let isEpisode = target.episodeGuid != nil

        // 1. Direct Episode Webpage (if provided in RSS)
        if let epLink = target.episodeLink, !epLink.isEmpty, URL(string: epLink) != nil {
            links.append(
                APIShareLinkItem(
                    service: "episode_web",
                    label: "Episode Webpage",
                    url: epLink,
                    is_episode_specific: true
                )
            )
        }

        // 2. Apple Podcasts link via public iTunes lookup
        let lookup = await PodcastDirectoryService.shared.lookupApplePodcastUrl(
            title: target.podcastTitle,
            feedUrl: target.feedUrl
        )
        if let appleUrl = lookup.appleUrl, !appleUrl.isEmpty {
            links.append(
                APIShareLinkItem(
                    service: "apple_podcasts",
                    label: "Apple Podcasts",
                    url: appleUrl,
                    is_episode_specific: false
                )
            )
        }

        // 3. Overcast & Pocket Casts links
        let searchTitle = (isEpisode ? "\(target.podcastTitle) \(target.episodeTitle ?? "")" : target.podcastTitle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let encoded = searchTitle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), !encoded.isEmpty {
            links.append(
                APIShareLinkItem(
                    service: "spotify",
                    label: "Spotify",
                    url: "https://open.spotify.com/search/\(encoded)",
                    is_episode_specific: isEpisode
                )
            )
            links.append(
                APIShareLinkItem(
                    service: "pocket_casts",
                    label: "Pocket Casts",
                    url: "https://pocketcasts.com/search?q=\(encoded)",
                    is_episode_specific: isEpisode
                )
            )
        }

        if let itunesId = lookup.itunesId, !itunesId.isEmpty {
            links.append(
                APIShareLinkItem(
                    service: "overcast",
                    label: "Overcast",
                    url: "https://overcast.fm/itunes\(itunesId)",
                    is_episode_specific: false
                )
            )
        }

        // 4. Open RSS Feed URL
        if let feed = target.feedUrl, !feed.isEmpty, URL(string: feed) != nil {
            links.append(
                APIShareLinkItem(
                    service: "rss",
                    label: "RSS Feed",
                    url: feed,
                    is_episode_specific: false
                )
            )
        }

        return APIShareLinksResponse(
            target_type: isEpisode ? "episode" : "podcast",
            title: target.episodeTitle ?? target.podcastTitle,
            links: links
        )
    }
}
