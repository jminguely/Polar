import Foundation
import UIKit

/// In-memory + background-persisted disk cache for podcast episode lists.
/// Avoids synchronous disk reads and JSON decoding on the main thread during SwiftUI rendering.
public final class EpisodeCacheManager {
    public static let shared = EpisodeCacheManager()

    private let fileManager = FileManager.default
    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "ch.minguely.polarr.episodecache.io", qos: .utility)

    private var memoryCache: [Int: [APIEpisode]] = [:]
    private var knownMissingIds: Set<Int> = []
    private let cacheFolderURL: URL

    private init() {
        let dir = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PolarrEpisodeCache", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        self.cacheFolderURL = dir

        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.clearMemoryCache()
        }
    }

    private func fileURL(for podcastId: Int) -> URL {
        cacheFolderURL.appendingPathComponent("podcast_\(podcastId)_episodes.json")
    }

    public func clearMemoryCache() {
        lock.lock()
        memoryCache.removeAll()
        knownMissingIds.removeAll()
        lock.unlock()
    }

    /// Instant O(1) memory lookup. Never performs disk I/O on the main thread if already loaded or preloaded.
    public func getCachedEpisodes(for podcastId: Int, allowDiskRead: Bool = false) -> [APIEpisode]? {
        lock.lock()
        if let cached = memoryCache[podcastId] {
            lock.unlock()
            return cached
        }
        if !allowDiskRead || knownMissingIds.contains(podcastId) {
            lock.unlock()
            return nil
        }
        lock.unlock()

        let url = fileURL(for: podcastId)
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([APIEpisode].self, from: data) else {
            lock.lock()
            knownMissingIds.insert(podcastId)
            lock.unlock()
            return nil
        }

        lock.lock()
        memoryCache[podcastId] = list
        knownMissingIds.remove(podcastId)
        lock.unlock()
        return list
    }

    /// Asynchronously loads cached episode files from disk into memory off the main thread.
    public func preloadFromDisk(for podcastIds: [Int]) async -> Bool {
        let idsToLoad: [Int] = {
            lock.lock()
            defer { lock.unlock() }
            return podcastIds.filter { memoryCache[$0] == nil && !knownMissingIds.contains($0) }
        }()

        guard !idsToLoad.isEmpty else { return false }

        return await Task.detached(priority: .utility) { [weak self] in
            guard let self = self else { return false }
            var loadedAny = false
            let decoder = JSONDecoder()

            for pid in idsToLoad {
                let url = self.fileURL(for: pid)
                if let data = try? Data(contentsOf: url),
                   let list = try? decoder.decode([APIEpisode].self, from: data) {
                    self.storeInMemory(list, for: pid)
                    loadedAny = true
                } else {
                    self.markMissingOnDisk(pid)
                }
            }
            return loadedAny
        }.value
    }

    private func storeInMemory(_ episodes: [APIEpisode], for podcastId: Int) {
        lock.withLock {
            memoryCache[podcastId] = episodes
            knownMissingIds.remove(podcastId)
        }
    }

    private func markMissingOnDisk(_ podcastId: Int) {
        lock.withLock {
            _ = knownMissingIds.insert(podcastId)
        }
    }

    public func hasMemoryOrDiskCache(for podcastId: Int) -> Bool {
        lock.lock()
        if memoryCache[podcastId] != nil {
            lock.unlock()
            return true
        }
        if knownMissingIds.contains(podcastId) {
            lock.unlock()
            return false
        }
        lock.unlock()
        return fileManager.fileExists(atPath: fileURL(for: podcastId).path)
    }

    public func saveEpisodes(_ episodes: [APIEpisode], for podcastId: Int) {
        lock.lock()
        memoryCache[podcastId] = episodes
        knownMissingIds.remove(podcastId)
        lock.unlock()

        let url = fileURL(for: podcastId)
        let snapshot = episodes
        ioQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
