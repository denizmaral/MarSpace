@testable import AppUpdate
import Foundation
import Synchronization

/// Answers the requests of a session with files, without a network. What a server sends is what the session gives to the download
final class DownloadServer: URLProtocol {
    struct Answer {
        var status = 200
        var parts: [Data]
    }

    private static let answers = Mutex<[URL: Answer]>([:])

    /// A release whose file is on this server
    ///
    /// - Parameter size: what the release says. nil: the truth
    static func release(_ version: ReleaseVersion, _ answer: Answer, name: String, size: Int? = nil) throws -> (Release, URLSessionConfiguration) {
        let url = URL(string: "https://\(UUID().uuidString.lowercased()).test/\(name)")!
        answers.withLock { $0[url] = answer }
        let kind = ReleaseAsset.Kind(name: name, version: version) ?? .legacyZip
        let asset = ReleaseAsset(kind: kind, name: name, url: url, size: size ?? answer.parts.reduce(0) { $0 + $1.count })
        let configuration = ReleaseFeed.sessionConfiguration(.now)
        configuration.protocolClasses = [Self.self]
        return (Release(version: version, page: url, asset: asset), configuration)
    }

    override static func canInit(with request: URLRequest) -> Bool { request.url.map { url in answers.withLock { $0[url] != nil } } ?? false }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let answer = Self.answers.withLock({ $0[url] }),
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for part in answer.parts { client?.urlProtocol(self, didLoad: part) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
