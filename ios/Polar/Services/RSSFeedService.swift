import Foundation

public struct ParsedRSSFeed: Sendable {
    public let feedUrl: String
    public let title: String
    public let author: String?
    public let description: String?
    public let artworkUrl: String?
    public let websiteUrl: String?
    public let episodes: [APIEpisode]
    public let etag: String?
    public let lastModified: String?
}

public enum RSSFetchResult: Sendable {
    case updated(ParsedRSSFeed)
    case notModified
}

/// Fast, zero-dependency on-device RSS 2.0 / Atom / iTunes podcast feed fetcher & XML parser.
/// Supports HTTP `ETag` and `If-Modified-Since` conditional requests (`304 Not Modified`)
/// so refreshing dozens of subscriptions finishes in ~1–2 seconds.
public final class RSSFeedService {
    public static let shared = RSSFeedService()

    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    public func fetchFeed(
        urlString: String,
        etag: String? = nil,
        lastModified: String? = nil
    ) async throws -> RSSFetchResult {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Polar/2.0 (Apple; Podcast Reader)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/rss+xml, application/xml, text/xml, */*;q=0.8", forHTTPHeaderField: "Accept")
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let lastModified, !lastModified.isEmpty {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        if http.statusCode == 304 {
            return .notModified
        }

        guard (200...299).contains(http.statusCode) else {
            throw NSError(
                domain: "PolarRSS",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Feed returned HTTP \(http.statusCode)"]
            )
        }

        let newETag = http.value(forHTTPHeaderField: "ETag")
        let newLastMod = http.value(forHTTPHeaderField: "Last-Modified")

        let parsed = try await Task.detached(priority: .userInitiated) {
            try RSSXMLParserDelegate.parse(
                data: data,
                feedUrl: trimmed,
                etag: newETag,
                lastModified: newLastMod
            )
        }.value

        return .updated(parsed)
    }
}

// MARK: - Streaming XMLParser Delegate

private final class RSSXMLParserDelegate: NSObject, XMLParserDelegate {
    private let feedUrl: String
    private let etag: String?
    private let lastModified: String?

    private var channelTitle: String = ""
    private var channelAuthor: String = ""
    private var channelDescription: String = ""
    private var channelSummary: String = ""
    private var channelArtwork: String = ""
    private var channelLink: String = ""

    private var inItem: Bool = false
    private var inChannelImage: Bool = false
    private var currentElement: String = ""
    private var currentText: String = ""

    private var itemGuid: String = ""
    private var itemTitle: String = ""
    private var itemDescription: String = ""
    private var itemContentEncoded: String = ""
    private var itemSummary: String = ""
    private var itemPubDate: String = ""
    private var itemLink: String = ""
    private var itemEnclosureUrl: String = ""
    private var itemDuration: String = ""

    private var episodes: [APIEpisode] = []
    private var seenGuids: Set<String> = []

    private let rfc2822Formatters: [DateFormatter] = {
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, d MMM yyyy HH:mm:ss zzz",
            "dd MMM yyyy HH:mm:ss Z",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        ]
        return formats.map { fmt in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = fmt
            return df
        }
    }()

    private init(feedUrl: String, etag: String?, lastModified: String?) {
        self.feedUrl = feedUrl
        self.etag = etag
        self.lastModified = lastModified
    }

    static func parse(
        data: Data,
        feedUrl: String,
        etag: String?,
        lastModified: String?
    ) throws -> ParsedRSSFeed {
        let delegate = RSSXMLParserDelegate(feedUrl: feedUrl, etag: etag, lastModified: lastModified)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        _ = parser.parse()

        let finalTitle = delegate.channelTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalDesc = (delegate.channelSummary.isEmpty ? delegate.channelDescription : delegate.channelSummary)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalAuthor = delegate.channelAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalArt = delegate.channelArtwork.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalLink = delegate.channelLink.trimmingCharacters(in: .whitespacesAndNewlines)

        return ParsedRSSFeed(
            feedUrl: feedUrl,
            title: finalTitle.isEmpty ? "Untitled Podcast" : finalTitle,
            author: finalAuthor.isEmpty ? nil : finalAuthor,
            description: finalDesc.isEmpty ? nil : finalDesc,
            artworkUrl: finalArt.isEmpty ? nil : finalArt,
            websiteUrl: finalLink.isEmpty ? nil : finalLink,
            episodes: delegate.episodes,
            etag: etag,
            lastModified: lastModified
        )
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let lower = elementName.lowercased()
        currentElement = lower
        currentText = ""

        if lower == "item" || lower == "entry" {
            inItem = true
            itemGuid = ""
            itemTitle = ""
            itemDescription = ""
            itemContentEncoded = ""
            itemSummary = ""
            itemPubDate = ""
            itemLink = ""
            itemEnclosureUrl = ""
            itemDuration = ""
        } else if !inItem && lower == "image" {
            inChannelImage = true
        } else if !inItem && lower == "itunes:image" {
            if let href = attributeDict["href"], !href.isEmpty {
                channelArtwork = href
            }
        } else if inItem && lower == "enclosure" {
            if let url = attributeDict["url"], !url.isEmpty {
                let type = (attributeDict["type"] ?? "").lowercased()
                if itemEnclosureUrl.isEmpty || type.hasPrefix("audio/") {
                    itemEnclosureUrl = url
                }
            }
        } else if inItem && lower == "link" {
            if let href = attributeDict["href"], !href.isEmpty {
                let rel = (attributeDict["rel"] ?? "").lowercased()
                if rel == "enclosure" {
                    itemEnclosureUrl = href
                } else if itemLink.isEmpty {
                    itemLink = href
                }
            }
        } else if !inItem && lower == "link" {
            if let href = attributeDict["href"], !href.isEmpty, channelLink.isEmpty {
                channelLink = href
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let str = String(data: CDATABlock, encoding: .utf8) {
            currentText += str
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let lower = elementName.lowercased()
        let value = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if inItem {
            switch lower {
            case "guid", "id":
                if itemGuid.isEmpty { itemGuid = value }
            case "title":
                if itemTitle.isEmpty { itemTitle = value }
            case "description":
                if itemDescription.isEmpty { itemDescription = value }
            case "content:encoded", "content":
                if itemContentEncoded.isEmpty { itemContentEncoded = value }
            case "itunes:summary":
                if itemSummary.isEmpty { itemSummary = value }
            case "pubdate", "published", "updated":
                if itemPubDate.isEmpty { itemPubDate = value }
            case "link":
                if itemLink.isEmpty && !value.isEmpty { itemLink = value }
            case "itunes:duration":
                if itemDuration.isEmpty { itemDuration = value }
            case "item", "entry":
                finishItem()
                inItem = false
            default:
                break
            }
        } else if inChannelImage {
            if lower == "url" && channelArtwork.isEmpty && !value.isEmpty {
                channelArtwork = value
            } else if lower == "image" {
                inChannelImage = false
            }
        } else {
            switch lower {
            case "title":
                if channelTitle.isEmpty { channelTitle = value }
            case "itunes:author", "author", "managingeditor":
                if channelAuthor.isEmpty { channelAuthor = value }
            case "description":
                if channelDescription.isEmpty { channelDescription = value }
            case "itunes:summary":
                if channelSummary.isEmpty { channelSummary = value }
            case "link":
                if channelLink.isEmpty && !value.isEmpty { channelLink = value }
            default:
                break
            }
        }
        currentText = ""
    }

    private func finishItem() {
        let title = itemTitle.isEmpty ? "Untitled Episode" : itemTitle
        let guid = !itemGuid.isEmpty ? itemGuid : (!itemEnclosureUrl.isEmpty ? itemEnclosureUrl : (!itemLink.isEmpty ? itemLink : title))
        guard !guid.isEmpty, seenGuids.insert(guid).inserted else { return }

        let desc: String
        if !itemDescription.isEmpty {
            desc = itemDescription
        } else if !itemContentEncoded.isEmpty {
            desc = itemContentEncoded
        } else {
            desc = itemSummary
        }

        let isoDate: String?
        if let parsed = parsePubDate(itemPubDate) {
            isoDate = SyncManager.formatISO8601(parsed)
        } else {
            isoDate = nil
        }

        let durSecs = Self.parseDuration(itemDuration)

        episodes.append(
            APIEpisode(
                guid: guid,
                title: title,
                description: desc,
                pub_date: isoDate,
                link: itemLink,
                enclosure_url: itemEnclosureUrl,
                duration_secs: durSecs,
                played: false,
                skipped: false
            )
        )
    }

    private func parsePubDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for df in rfc2822Formatters {
            if let d = df.date(from: trimmed) {
                return d
            }
        }
        return SyncManager.parseServerDate(trimmed)
    }

    private static func parseDuration(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let direct = Int(trimmed), direct > 0 {
            return direct
        }
        if let directDouble = Double(trimmed), directDouble > 0 {
            return Int(directDouble)
        }
        let parts = trimmed.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        } else if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        return nil
    }
}
