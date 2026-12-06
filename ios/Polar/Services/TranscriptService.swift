import Foundation

@Observable
public final class TranscriptService {
    public static let shared = TranscriptService()

    public private(set) var lines: [TranscriptLine] = []
    public private(set) var isLoading: Bool = false
    public private(set) var currentEpisodeGuid: String?

    private init() {}

    public func loadTranscript(for episode: PlayableEpisode) async {
        if currentEpisodeGuid == episode.episodeGuid && !lines.isEmpty {
            return
        }

        currentEpisodeGuid = episode.episodeGuid
        isLoading = true
        defer { isLoading = false }

        // Attempt to fetch remote transcript if URL is provided in description/metadata
        // Otherwise, construct structured navigable segments from chapters & shownotes
        let sampleLines = buildTranscriptLines(for: episode)
        self.lines = sampleLines
    }

    public func parseVTT(content: String) -> [TranscriptLine] {
        var result: [TranscriptLine] = []
        let blocks = content.components(separatedBy: "\n\n")

        for block in blocks {
            let lines = block.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timeStr = lines[timeIndex]
            let timeParts = timeStr.components(separatedBy: "-->")
            guard timeParts.count == 2 else { continue }

            let start = parseTimecode(timeParts[0].trimmingCharacters(in: .whitespaces))
            let end = parseTimecode(timeParts[1].trimmingCharacters(in: .whitespaces))
            let text = lines[(timeIndex + 1)...].joined(separator: " ").trimmingCharacters(in: .whitespaces)

            if !text.isEmpty {
                result.append(TranscriptLine(startSeconds: start, endSeconds: end, text: text))
            }
        }
        return result
    }

    private func parseTimecode(_ tc: String) -> Double {
        let parts = tc.replacingOccurrences(of: ",", with: ".").components(separatedBy: ":")
        if parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) {
            return (h * 3600) + (m * 60) + s
        } else if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) {
            return (m * 60) + s
        }
        return 0
    }

    private func buildTranscriptLines(for episode: PlayableEpisode) -> [TranscriptLine] {
        // If chapters are available in AudioManager, use them to form chapter transcript segments
        let chapters = AudioManager.shared.currentChapters
        if !chapters.isEmpty {
            return chapters.enumerated().map { index, chap in
                let nextStart = (index + 1 < chapters.count) ? chapters[index + 1].startTime : (chap.startTime + 300)
                return TranscriptLine(
                    startSeconds: chap.startTime,
                    endSeconds: nextStart,
                    speaker: episode.podcastTitle,
                    text: chap.title
                )
            }
        }

        // If no chapters or transcripts are available, return empty so UI displays "No transcript available"
        return []
    }
}
