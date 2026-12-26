import SwiftUI
import UIKit

public struct ShareTarget: Identifiable, Equatable {
    public var id: String {
        "\(podcastId ?? 0)_\(feedUrl ?? "")_\(episodeGuid ?? "show")"
    }
    public let podcastId: Int?
    public let feedUrl: String?
    public let podcastTitle: String
    public let artworkUrl: String?
    public let episodeGuid: String?
    public let episodeTitle: String?
    public let episodeLink: String?

    public var isEpisode: Bool {
        episodeGuid != nil || episodeTitle != nil
    }

    public init(
        podcastId: Int? = nil,
        feedUrl: String? = nil,
        podcastTitle: String,
        artworkUrl: String? = nil,
        episodeGuid: String? = nil,
        episodeTitle: String? = nil,
        episodeLink: String? = nil
    ) {
        self.podcastId = podcastId
        self.feedUrl = feedUrl
        self.podcastTitle = podcastTitle
        self.artworkUrl = artworkUrl
        self.episodeGuid = episodeGuid
        self.episodeTitle = episodeTitle
        self.episodeLink = episodeLink
    }
}

public struct ShareLinksSheet: View {
    @Environment(\.dismiss) private var dismiss
    public let target: ShareTarget

    @State private var links: [APIShareLinkItem] = []
    @State private var isLoading: Bool = true
    @State private var copiedLinkId: String? = nil
    @State private var errorNotice: String? = nil

    public init(target: ShareTarget) {
        self.target = target
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                BrandTheme.bgPrimary.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 16) {
                    // Header Tile (No uppercase eyebrow)
                    HStack(spacing: 12) {
                        AsyncArtworkView(urlString: target.artworkUrl, size: 52, isCircular: true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(target.episodeTitle ?? target.podcastTitle)
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                                .lineLimit(2)

                            if target.isEpisode {
                                Text(target.podcastTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(HelvetTheme.inkSecondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()
                    }
                    .padding(14)
                    .polarCard(cornerRadius: HelvetTheme.radiusCard)

                    if isLoading {
                        VStack(spacing: 12) {
                            Spacer()
                            ProgressView()
                                .tint(BrandTheme.cyan)
                            Text("Finding share links...")
                                .font(.system(size: 13))
                                .foregroundStyle(BrandTheme.textSecondary)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else if links.isEmpty {
                        VStack(spacing: 10) {
                            Spacer()
                            Image(systemName: "link.badge.plus")
                                .font(.system(size: 36, weight: .light))
                                .foregroundStyle(BrandTheme.textMuted)
                            Text("No shareable links found")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BrandTheme.textPrimary)
                            if let notice = errorNotice {
                                Text(notice)
                                    .font(.system(size: 12))
                                    .foregroundStyle(BrandTheme.textMuted)
                                    .multilineTextAlignment(.center)
                            }
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        ScrollView {
                            VStack(spacing: 10) {
                                ForEach(links) { item in
                                    shareServiceRow(item)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BrandTheme.cyan)
                }
            }
            .task {
                await loadLinks()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func shareServiceRow(_ item: APIShareLinkItem) -> some View {
        let style = serviceStyle(for: item.service)
        let isCopied = copiedLinkId == item.id

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(HelvetTheme.canvas)
                    .frame(width: 40, height: 40)

                Image(systemName: style.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.label)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)

                Text(shortDisplayURL(item.url))
                    .font(.caption2.monospaced())
                    .foregroundStyle(HelvetTheme.inkTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // Copy Link button
            Button {
                UIPasteboard.general.string = item.url
                let generator = UINotificationFeedbackGenerator()
                generator.notificationOccurred(.success)
                withAnimation(.easeInOut(duration: 0.15)) {
                    copiedLinkId = item.id
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    if copiedLinkId == item.id {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            copiedLinkId = nil
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc.fill")
                        .font(.caption.weight(.bold))
                    if isCopied {
                        Text("Copied")
                            .font(.system(.caption2, design: .rounded, weight: .bold))
                    }
                }
                .foregroundStyle(isCopied ? HelvetTheme.positive : HelvetTheme.inkPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(HelvetTheme.canvas, in: Capsule())
            }
            .buttonStyle(.plain)

            // Native iOS Share Sheet
            if let shareURL = URL(string: item.url) {
                ShareLink(item: shareURL) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HelvetTheme.accentOnFill)
                        .frame(width: 36, height: 36)
                        .background(HelvetTheme.accentFill, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .polarCard(cornerRadius: HelvetTheme.radiusCard)
    }

    private func serviceStyle(for service: String) -> (icon: String, color: Color) {
        switch service {
        case "apple_podcasts":
            return ("antenna.radiowaves.left.and.right", HelvetTheme.inkPrimary)
        case "acast":
            return ("waveform.circle.fill", HelvetTheme.inkPrimary)
        case "webpage":
            return ("safari.fill", HelvetTheme.inkPrimary)
        case "rss":
            return ("dot.radiowaves.up.forward", HelvetTheme.inkPrimary)
        default:
            return ("link", HelvetTheme.inkPrimary)
        }
    }

    private func shortDisplayURL(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
    }

    private func loadLinks() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let res = try await APIClient.shared.resolveShareLinks(
                podcastId: target.podcastId,
                feedUrl: target.feedUrl,
                podcastTitle: target.podcastTitle,
                episodeGuid: target.episodeGuid,
                episodeTitle: target.episodeTitle,
                episodeLink: target.episodeLink
            )
            links = res.links
        } catch {
            // Offline fallback: provide local webpage / RSS links if known
            var fallback: [APIShareLinkItem] = []
            if let epLink = target.episodeLink, epLink.hasPrefix("http") {
                let isAcast = epLink.lowercased().contains("acast.com") || epLink.lowercased().contains("aca.st")
                fallback.append(
                    APIShareLinkItem(
                        service: isAcast ? "acast" : "webpage",
                        label: isAcast ? "Acast" : "Original Webpage",
                        url: epLink,
                        is_episode_specific: true
                    )
                )
            }
            if let feed = target.feedUrl, feed.hasPrefix("http") {
                fallback.append(
                    APIShareLinkItem(
                        service: "rss",
                        label: "RSS Feed",
                        url: feed,
                        is_episode_specific: false
                    )
                )
            }
            links = fallback
            if fallback.isEmpty {
                errorNotice = error.localizedDescription
            }
        }
    }
}
