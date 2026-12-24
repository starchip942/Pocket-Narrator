import CryptoKit
import Foundation
import TTSCore

/// Downloads model files with a background URLSession, so big downloads continue when the app is in the
/// background (spec §8). Files already complete on disk are skipped, and a file that stopped partway (lost
/// connection, Cancel) keeps the system's resume data next to it (`<file>.resume`), so the next try carries on
/// from where it stopped instead of starting a multi-GB file again. Every file with a published SHA-256 is verified.
final class DownloadManager: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = DownloadManager()
    static let sessionID = "pocketnarrator.model-downloads"

    /// Set by the app delegate when iOS relaunches the app for finished background downloads.
    var backgroundCompletionHandler: (() -> Void)?

    private lazy var session: URLSession = {
        #if targetEnvironment(simulator)
        // CI's simulator doesn't run the system's background download service, so every download would fail there.
        let config = URLSessionConfiguration.default
        #else
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        #endif
        config.timeoutIntervalForResource = 60 * 60 * 6
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private struct Pending {
        let destination: URL
        let continuation: CheckedContinuation<Void, Error>
        let onBytes: @Sendable (Int64) -> Void
    }

    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]
    private var movedOK: Set<Int> = []

    enum DownloadError: LocalizedError {
        case notEnoughSpace(needed: Int64)
        case checksumMismatch(String)
        case badResponse(Int)

        var errorDescription: String? {
            switch self {
            case .notEnoughSpace(let n): return "Not enough storage. This download needs \(SizeFormatter.string(fromBytes: n))."
            case .checksumMismatch: return "The download was damaged. Try again."
            case .badResponse(let code): return "The download failed (error \(code)). Try again later."
            }
        }
    }

    /// Recreate the background session after iOS relaunches the app, so finished downloads are delivered.
    func reconnect() { _ = session }

    /// Fetch the file list for a source (pinned revision) from the host.
    func listFiles(_ source: RemoteSource) async throws -> [RemoteFile] {
        let (data, response) = try await URLSession.shared.data(from: source.listingURL)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw DownloadError.badResponse(http.statusCode) }
        return try source.files(fromListing: data)
    }

    /// Download `files` into `directory`. `progress` is called with the running total.
    func download(_ files: [RemoteFile], into directory: URL, wifiOnly: Bool,
                  progress: @escaping @Sendable (DownloadProgress) -> Void) async throws {
        let total = files.reduce(Int64(0)) { $0 + $1.size }
        var done: Int64 = 0
        var missing: [RemoteFile] = []
        for file in files {
            let ready = try await isReady(file, in: directory)
            if !ready { missing.append(file) }
        }
        for file in files where !missing.contains(file) { done += file.size }

        let needed = missing.reduce(Int64(0)) { $0 + $1.size }
        if needed + DeviceCapability.storageSafetyMarginBytes > DeviceInfo.freeDiskBytes() {
            throw DownloadError.notEnoughSpace(needed: needed)
        }
        progress(DownloadProgress(totalBytes: total, completedBytes: done))

        for file in missing {
            try Task.checkCancellation()
            let destination = directory.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let base = done
            try await downloadOne(file, to: destination, wifiOnly: wifiOnly) { written in
                progress(DownloadProgress(totalBytes: total, completedBytes: base + written))
            }
            guard try await Self.matches(file, at: destination) else {
                try? FileManager.default.removeItem(at: destination)
                throw DownloadError.checksumMismatch(file.path)
            }
            try? FileManager.default.removeItem(at: Self.uncheckedMarker(for: destination))
            done += file.size
            progress(DownloadProgress(totalBytes: total, completedBytes: done))
        }
    }

    static func isComplete(_ file: RemoteFile, in directory: URL) -> Bool {
        let url = directory.appendingPathComponent(file.path)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64 else { return false }
        return size == file.size
    }

    /// On disk in full. A file that finished while the app was closed hasn't been checked yet: do it now.
    private func isReady(_ file: RemoteFile, in directory: URL) async throws -> Bool {
        guard Self.isComplete(file, in: directory) else { return false }
        let url = directory.appendingPathComponent(file.path)
        let marker = Self.uncheckedMarker(for: url)
        guard FileManager.default.fileExists(atPath: marker.path) else { return true }
        let good = try await Self.matches(file, at: url)
        if !good { try? FileManager.default.removeItem(at: url) }
        try? FileManager.default.removeItem(at: marker)
        return good
    }

    private static func uncheckedMarker(for url: URL) -> URL { url.appendingPathExtension("unchecked") }

    /// True when the file has the published SHA-256 (or none was published).
    private static func matches(_ file: RemoteFile, at url: URL) async throws -> Bool {
        guard let expected = file.sha256?.lowercased() else { return true }
        return try await Task.detached(priority: .utility) { try sha256(of: url) }.value == expected
    }

    /// Streaming SHA-256 (1 MB blocks), so multi-GB files don't load into memory.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The system resumes with the network rule the download started with, so each rule has its own file. After the
    /// Wi-Fi setting changes, a half-done file starts again rather than using mobile data (or waiting for Wi-Fi forever).
    static func resumeDataURL(for destination: URL, wifiOnly: Bool) -> URL {
        destination.appendingPathExtension(wifiOnly ? "resume" : "resume-any")
    }

    /// Keeps what the system needs to carry on with this file later.
    static func saveResumeData(_ data: Data?, for destination: URL, from task: URLSessionTask) {
        guard let data, !data.isEmpty else { return }
        let wifiOnly = task.originalRequest?.allowsCellularAccess == false
        try? data.write(to: resumeDataURL(for: destination, wifiOnly: wifiOnly), options: .atomic)
    }

    /// Where a task's file goes. After an app update the app's folder has a new path, so the part after
    /// Application Support is put on the current one.
    static func destination(of task: URLSessionTask) -> URL? {
        guard let path = task.taskDescription else { return nil }
        guard let folder = path.range(of: "/Application Support/") else { return URL(fileURLWithPath: path) }
        return AppPaths.applicationSupport.appendingPathComponent(String(path[folder.upperBound...]))
    }

    /// The system carries on with a download after the app was closed. Take that one over instead of fetching the same
    /// gigabytes twice.
    private func stopLeftover(for destination: URL) async {
        for case let task as URLSessionDownloadTask in await session.allTasks
        where lock.withLock({ pending[task.taskIdentifier] == nil }) && Self.destination(of: task)?.path == destination.path {
            let data: Data? = await withCheckedContinuation { done in task.cancel { done.resume(returning: $0) } }
            Self.saveResumeData(data, for: destination, from: task)
        }
    }

    private func downloadOne(_ file: RemoteFile, to destination: URL, wifiOnly: Bool,
                             onBytes: @escaping @Sendable (Int64) -> Void) async throws {
        var request = URLRequest(url: file.url)
        request.allowsCellularAccess = !wifiOnly
        request.allowsExpensiveNetworkAccess = !wifiOnly // a phone's hotspot is mobile data too
        await stopLeftover(for: destination)
        try Task.checkCancellation()
        let resumeURL = Self.resumeDataURL(for: destination, wifiOnly: wifiOnly)
        try? FileManager.default.removeItem(at: Self.resumeDataURL(for: destination, wifiOnly: !wifiOnly))
        let task: URLSessionDownloadTask
        if let resumeData = try? Data(contentsOf: resumeURL) {
            try? FileManager.default.removeItem(at: resumeURL)
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            task = session.downloadTask(with: request)
        }
        task.taskDescription = destination.path // lets a relaunched app still put the file in the right place
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                pending[task.taskIdentifier] = Pending(destination: destination, continuation: continuation, onBytes: onBytes)
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel { data in Self.saveResumeData(data, for: destination, from: task) }
        }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        lock.lock(); let entry = pending[downloadTask.taskIdentifier]; lock.unlock()
        entry?.onBytes(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        lock.lock(); let entry = pending[downloadTask.taskIdentifier]; lock.unlock()
        // After a relaunch `pending` is empty; the destination travels in taskDescription.
        guard let destination = entry?.destination ?? Self.destination(of: downloadTask)
        else { return }
        // 206 is a resumed download.
        if let http = downloadTask.response as? HTTPURLResponse, ![200, 206].contains(http.statusCode) { return }
        // The temp file disappears when this method returns: move it now.
        try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        // Finished while the app was closed: nobody is waiting to check it, so note that it still has to be done.
        if entry == nil { FileManager.default.createFile(atPath: Self.uncheckedMarker(for: destination).path, contents: nil) }
        if (try? FileManager.default.moveItem(at: location, to: destination)) != nil, entry != nil {
            lock.lock(); movedOK.insert(downloadTask.taskIdentifier); lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let entry = pending.removeValue(forKey: task.taskIdentifier)
        let moved = movedOK.remove(task.taskIdentifier) != nil
        lock.unlock()
        if let error, let destination = Self.destination(of: task) {
            let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            Self.saveResumeData(resumeData, for: destination, from: task)
        }
        guard let entry else { return }
        if let error {
            entry.continuation.resume(throwing: error)
        } else if let http = task.response as? HTTPURLResponse, ![200, 206].contains(http.statusCode) {
            entry.continuation.resume(throwing: DownloadError.badResponse(http.statusCode))
        } else if !moved {
            entry.continuation.resume(throwing: CocoaError(.fileWriteUnknown))
        } else {
            entry.continuation.resume()
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            let handler = self.backgroundCompletionHandler
            self.backgroundCompletionHandler = nil
            handler?()
        }
    }
}
