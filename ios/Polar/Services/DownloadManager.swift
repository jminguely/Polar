import Foundation
import Observation

/// Native offline audio download manager. Saves MP3 audio files to local storage for airplane mode and offline playback.
@Observable
public final class DownloadManager: NSObject {
    public static let shared = DownloadManager()

    public enum DownloadState: Equatable {
        case notDownloaded
        case downloading(progress: Double)
        case downloaded(fileURL: URL)
    }

    public var downloadStates: [String: DownloadState] = [:]

    /// In-memory index of downloaded safe filenames to avoid `FileManager.fileExists` disk syscalls during list scrolling.
    public private(set) var downloadedFileNames: Set<String> = []

    @ObservationIgnored private var activeTasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var taskToGuid: [Int: String] = [:]
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private var lastProgressEmit: [String: Date] = [:]

    @ObservationIgnored private let fileManager = FileManager.default
    @ObservationIgnored private let downloadsFolderURL: URL
    @ObservationIgnored private let safeFileNameCache: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>()
        c.countLimit = 4000
        return c
    }()

    private override init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("PolarDownloads", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        self.downloadsFolderURL = folder
        super.init()

        let config = URLSessionConfiguration.default
        session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        scanExistingDownloads()
    }

    public func scanExistingDownloads() {
        guard let files = try? fileManager.contentsOfDirectory(at: downloadsFolderURL, includingPropertiesForKeys: nil) else { return }
        var foundNames: Set<String> = []
        for file in files where file.pathExtension.lowercased() == "mp3" {
            let safeName = file.deletingPathExtension().lastPathComponent
            foundNames.insert(safeName)
            downloadStates[safeName] = .downloaded(fileURL: file)
        }
        downloadedFileNames = foundNames
    }

    public func safeFileName(for guid: String) -> String {
        let key = NSString(string: guid)
        if let cached = safeFileNameCache.object(forKey: key) {
            return cached as String
        }
        let clean = guid.components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        let result = clean.isEmpty ? "\(guid.hashValue)" : (clean.count > 48 ? String(clean.prefix(48)) : clean)
        safeFileNameCache.setObject(NSString(string: result), forKey: key)
        return result
    }

    public func localFileURL(for guid: String) -> URL? {
        let safeName = safeFileName(for: guid)
        guard downloadedFileNames.contains(safeName) else { return nil }
        let target = downloadsFolderURL.appendingPathComponent(safeName + ".mp3")
        return target
    }

    /// Fast O(1) in-memory check — zero disk syscalls.
    public func isDownloaded(guid: String) -> Bool {
        return downloadedFileNames.contains(safeFileName(for: guid))
    }

    public func startDownload(guid: String, urlString: String) {
        guard let url = URL(string: urlString) else { return }
        if isDownloaded(guid: guid) { return }

        downloadStates[guid] = .downloading(progress: 0.0)
        let task = session.downloadTask(with: url)
        activeTasks[guid] = task
        taskToGuid[task.taskIdentifier] = guid
        task.resume()
    }

    public func deleteDownload(guid: String) {
        let safeName = safeFileName(for: guid)
        let target = downloadsFolderURL.appendingPathComponent(safeName + ".mp3")
        try? fileManager.removeItem(at: target)
        downloadedFileNames.remove(safeName)
        downloadStates[guid] = .notDownloaded
        downloadStates.removeValue(forKey: safeName)
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let guid = taskToGuid[downloadTask.taskIdentifier] else { return }
        if totalBytesExpectedToWrite > 0 {
            let now = Date()
            if let last = lastProgressEmit[guid], now.timeIntervalSince(last) < 0.2 {
                return
            }
            lastProgressEmit[guid] = now
            let pct = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            downloadStates[guid] = .downloading(progress: pct)
        }
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let guid = taskToGuid[downloadTask.taskIdentifier] else { return }
        let safeName = safeFileName(for: guid)
        let targetURL = downloadsFolderURL.appendingPathComponent(safeName + ".mp3")
        try? fileManager.removeItem(at: targetURL)
        do {
            try fileManager.moveItem(at: location, to: targetURL)
            downloadedFileNames.insert(safeName)
            downloadStates[guid] = .downloaded(fileURL: targetURL)
        } catch {
            print("Failed to save download: \(error)")
            downloadStates[guid] = .notDownloaded
        }
        activeTasks.removeValue(forKey: guid)
        taskToGuid.removeValue(forKey: downloadTask.taskIdentifier)
        lastProgressEmit.removeValue(forKey: guid)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error, let guid = taskToGuid[task.taskIdentifier] {
            print("Download failed: \(error)")
            downloadStates[guid] = .notDownloaded
            activeTasks.removeValue(forKey: guid)
            taskToGuid.removeValue(forKey: task.taskIdentifier)
            lastProgressEmit.removeValue(forKey: guid)
        }
    }
}
