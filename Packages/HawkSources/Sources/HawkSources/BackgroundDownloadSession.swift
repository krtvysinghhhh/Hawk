import Foundation
import HawkCore
import HawkSecurity

/// The OS owns transfers in the app process. Each task carries enough metadata
/// to recover a completed download after the app is relaunched.
final class BackgroundDownloadSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = BackgroundDownloadSession()
    static let identifier = "com.hawk.music.offline.v1"
    private let lock = NSLock()
    private var completions: [Int: CheckedContinuation<(URL, URLResponse), Error>] = [:]
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var backgroundCompletion: (@Sendable () -> Void)?
    private let recoveryWrites = DispatchGroup()

    private var session: URLSession!
    override init() {
        super.init()
        #if os(iOS)
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        #else
        let configuration = URLSessionConfiguration.default
        #endif
        configuration.httpMaximumConnectionsPerHost = 3
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 3600
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func reconnect(completion: @escaping @Sendable () -> Void) {
        lock.lock(); backgroundCompletion = completion; lock.unlock()
        _ = session
    }

    func hasTransfer(songId: String) async -> Bool {
        let current = await session.allTasks
        let matching = current.first { task in
            guard task.state == .running || task.state == .suspended,
                  let data = task.taskDescription.flatMap({ Data(base64Encoded: $0) }),
                  let song = try? JSONDecoder().decode(Song.self, from: data) else { return false }
            return song.id == songId
        }
        if let download = matching as? URLSessionDownloadTask { register(download, songId: songId) }
        return matching != nil
    }

    private func register(_ task: URLSessionDownloadTask, songId: String) {
        lock.lock(); tasks[songId] = task; lock.unlock()
    }

    func download(song: Song, url: URL, headers: [String: String]) async throws -> (URL, URLResponse) {
        var request = URLRequest(url: url)
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        let task: URLSessionDownloadTask
        if let resume = try? Data(contentsOf: resumeURL(song.id)) {
            task = session.downloadTask(withResumeData: resume)
        } else { task = session.downloadTask(with: request) }
        task.taskDescription = try JSONEncoder().encode(song).base64EncodedString()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                completions[task.taskIdentifier] = continuation
                tasks[song.id] = task
                lock.unlock()
                task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: { task.cancel() }
    }

    private func resumeURL(_ id: String) -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("HAWKDownloadResume", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(CryptoUtils.sha256Hex(id) + ".resume")
    }

    @discardableResult func pause(songId: String) -> Bool {
        lock.lock()
        let task = tasks[songId]
        lock.unlock()
        task?.cancel(byProducingResumeData: { [weak self] data in
            guard let self, let data else { return }
            try? data.write(to: self.resumeURL(songId), options: .atomic)
        })
        return task != nil
    }

    func cancel(songId: String) {
        lock.lock()
        let task = tasks[songId]
        task?.taskDescription = nil
        lock.unlock()
        task?.cancel()
        discardResumeData(songId: songId)
    }

    func discardResumeData(songId: String) {
        try? FileManager.default.removeItem(at: resumeURL(songId))
    }

    func processingFinished() { recoveryWrites.leave() }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > 500 * 1024 * 1024 || totalBytesExpectedToWrite > 500 * 1024 * 1024 {
            downloadTask.cancel()
            return
        }
        guard let data = downloadTask.taskDescription.flatMap({ Data(base64Encoded: $0) }),
              let song = try? JSONDecoder().decode(Song.self, from: data) else { return }
        let progress = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        Task { await DownloadManager.shared.receiveBackgroundProgress(songId: song.id, progress: progress) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response else { throw HawkError.networkError("Missing download response") }
            let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("HAWKDownloadStaging", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let staged = directory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: staged)
            lock.lock()
            let completion = completions.removeValue(forKey: downloadTask.taskIdentifier)
            lock.unlock()
            if let completion {
                recoveryWrites.enter()
                completion.resume(returning: (staged, response))
            }
            else if let data = downloadTask.taskDescription.flatMap({ Data(base64Encoded: $0) }),
                    let song = try? JSONDecoder().decode(Song.self, from: data) {
                recoveryWrites.enter()
                Task {
                    await DownloadManager.shared.recoverBackgroundDownload(song: song, stagedURL: staged, response: response)
                    recoveryWrites.leave()
                }
            }
        } catch { finish(downloadTask, error: error) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(task, error: error) }
        lock.lock()
        tasks = tasks.filter { $0.value.taskIdentifier != task.taskIdentifier }
        lock.unlock()
    }

    private func finish(_ task: URLSessionTask, error: Error) {
        if let resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
           let data = task.taskDescription.flatMap({ Data(base64Encoded: $0) }),
           let song = try? JSONDecoder().decode(Song.self, from: data) {
            try? resume.write(to: resumeURL(song.id), options: .atomic)
        }
        lock.lock()
        let completion = completions.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        completion?.resume(throwing: error)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let completion = backgroundCompletion
        backgroundCompletion = nil
        lock.unlock()
        if let completion { recoveryWrites.notify(queue: .main, execute: completion) }
    }
}

/// Reattaches the OS background transfer session from the app delegate.
public enum HawkBackgroundDownloads {
    public static func handleEvents(identifier: String, completion: @escaping @Sendable () -> Void) {
        guard identifier == BackgroundDownloadSession.identifier else { completion(); return }
        BackgroundDownloadSession.shared.reconnect(completion: completion)
    }
}
