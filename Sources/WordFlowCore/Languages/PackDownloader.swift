import Foundation

public protocol PackDownloading: Sendable {
    /// Downloads to a temporary file the caller must consume. `progress` runs from 0 to 1.
    func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL
}

/// The only network code in the app. It runs when the user clicks Download, and talks to Hugging Face
/// and the servers it redirects to.
public final class PackDownloader: NSObject, PackDownloading {
    public override init() {}

    public func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 30
        // The default names the app and system versions.
        configuration.httpAdditionalHeaders = ["User-Agent": "WordFlow"]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let delegate = TransferDelegate(progress: progress)
        do {
            let (file, response) = try await session.download(from: url, delegate: delegate)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                try? FileManager.default.removeItem(at: file)
                throw InstallError.server
            }
            return file
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .networkConnectionLost, .dataNotAllowed: throw InstallError.offline
            case .cannotWriteToFile, .cannotCreateFile: throw InstallError.noSpace
            default: throw InstallError.server
            }
        }
    }
}

private final class TransferDelegate: NSObject, URLSessionDownloadDelegate {
    private let progress: @Sendable (Double) -> Void

    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        // The async download call reports no bytes to its delegate, but the task's own progress does.
        observation = task.progress.observe(\.fractionCompleted) { [progress] value, _ in progress(value.fractionCompleted) }
    }

    private nonisolated(unsafe) var observation: NSKeyValueObservation?

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        // Never fall back to an unencrypted connection.
        request.url?.scheme == "https" ? request : nil
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
