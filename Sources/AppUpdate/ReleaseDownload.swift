import Common
import Foundation
import Synchronization

public enum ReleaseDownloadError: Error, Equatable, CustomStringConvertible {
    case request(String)
    case httpStatus(Int)
    case size(received: Int, declared: Int)

    public var description: String {
        switch self {
            case .request(let reason): reason
            case .httpStatus(let status): "HTTP status \(status)"
            case .size(let received, let declared): "\(received) of \(declared) bytes"
        }
    }
}

extension ReleaseAsset {
    /// Downloads the file of the release into the folder. One that has another size than the release says isn't kept, and one that gets larger
    /// is stopped on the way
    ///
    /// - Parameter name: of the file, e.g. the one that the release gives it
    /// - Parameter progress: the part that has arrived, 0 to 1. Called for each percent, on a thread of the session
    public func download(
        into folder: URL,
        as name: String,
        _ configuration: URLSessionConfiguration = ReleaseFeed.sessionConfiguration(.now),
        progress: @escaping @Sendable (Double) -> Void = { _ in },
    ) async throws(ReleaseDownloadError) -> URL {
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let watch = DownloadWatch(size: size, progress: progress)
        let end = UpdateStep.download.begin()
        defer { end(" bytes=\(watch.received) of=\(size)") } // Also of one that failed: whether it was slow or stopped early
        let destination = folder.appending(path: name)
        let response: URLResponse
        do {
            let file: URL
            (file, response) = try await session.download(for: ReleaseFeed.request(url, accept: "application/octet-stream"), delegate: watch)
            try FileManager.default.moveItem(at: file, to: destination)
        } catch {
            if let received = watch.tooMany { throw .size(received: received, declared: size) }
            throw .request(error.localizedDescription)
        }
        do throws(ReleaseDownloadError) {
            guard let status = (response as? HTTPURLResponse)?.statusCode else { throw .request("not an HTTP answer") }
            guard status == 200 else { throw .httpStatus(status) }
            let received = (try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard received == size else { throw .size(received: received, declared: size) }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }
}

/// The async download of a session doesn't tell its delegate how far it is, its task does
private final class DownloadWatch: NSObject, URLSessionTaskDelegate {
    private struct State {
        var task: URLSessionTask?
        var observation: NSKeyValueObservation?
        var percent = 0
        var tooMany: Int?
    }

    private let size: Int
    private let progress: @Sendable (Double) -> Void
    private let state = Mutex(State())

    init(size: Int, progress: @escaping @Sendable (Double) -> Void) { (self.size, self.progress) = (size, progress) }

    var received: Int { state.withLock { Int($0.task?.countOfBytesReceived ?? 0) } }

    /// The bytes that had arrived when the download was stopped, because the release has fewer
    var tooMany: Int? { state.withLock { $0.tooMany } }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let observation = task.observe(\.countOfBytesReceived) { [weak self] task, _ in self?.received(task) }
        state.withLock { ($0.task, $0.observation) = (task, observation) }
    }

    private func received(_ task: URLSessionTask) {
        let bytes = Int(task.countOfBytesReceived)
        // An error page is no part of the file
        guard size > 0, (task.response as? HTTPURLResponse)?.statusCode == 200 else { return }
        if bytes > size {
            state.withLock { $0.tooMany = bytes }
            return task.cancel()
        }
        let percent = bytes * 100 / size
        let isNew = state.withLock { state in
            defer { state.percent = max(state.percent, percent) }
            return percent > state.percent
        }
        if isNew { progress(Double(percent) / 100) }
    }
}
