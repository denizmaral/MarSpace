import Common
import Foundation

public struct Release: Equatable, Sendable {
    public let version: ReleaseVersion
    /// The page of the release, for people
    public let page: URL
    public let asset: ReleaseAsset
}

/// The file of a release that has the app
public struct ReleaseAsset: Equatable, Sendable {
    public let kind: Kind
    public let name: String
    public let url: URL
    public let size: Int

    public enum Kind: Equatable, Sendable {
        /// `MarSpace-vX.Y.Z-macosA.B.dmg`. Installed versions read the name: its format is frozen
        case diskImage(minimumMacOS: MacOSVersion)
        /// `MarSpace-vX.Y.Z.zip`, the releases up to 0.0.7
        case legacyZip

        /// nil: the file isn't the app of the release
        public init?(name: String, version: ReleaseVersion) {
            let prefix = ReleaseAsset.prefix(version)
            if name == prefix + ".zip" {
                self = .legacyZip
            } else if name.hasPrefix(prefix + "-macos"), name.hasSuffix(".dmg"),
                      let minimum = MacOSVersion(String(name.dropFirst(prefix.count + "-macos".count).dropLast(".dmg".count)))
            {
                self = .diskImage(minimumMacOS: minimum)
            } else {
                return nil
            }
        }
    }

    public static func diskImageName(_ version: ReleaseVersion, minimumMacOS: MacOSVersion) -> String {
        "\(prefix(version))-macos\(minimumMacOS).dmg"
    }

    private static func prefix(_ version: ReleaseVersion) -> String { "MarSpace-\(version.tag)" }
}

public enum ReleaseFeedError: Error, Equatable, CustomStringConvertible {
    case request(String)
    case httpStatus(Int)
    case unreadableAnswer(String)
    case noAsset(ReleaseVersion)

    public var description: String {
        switch self {
            case .request(let reason): "can't ask for the latest release: \(reason)"
            case .httpStatus(let status): "the question for the latest release got HTTP status \(status)"
            case .unreadableAnswer(let reason): "can't read the latest release: \(reason)"
            case .noAsset(let version): "release \(version) has no file with the app"
        }
    }
}

/// Where the releases are, and what they are made of: the releases API of GitHub
public struct ReleaseFeed: Sendable {
    public typealias Transport = @Sendable (URLRequest, URLSessionConfiguration) async throws -> (Data, URLResponse)

    /// Who waits for the answer
    public enum Check: Sendable {
        /// Nobody: without a network it waits until there is one ("Open at login" before the network is up)
        case byItself
        /// Somebody: without a network it fails at once
        case now
    }

    private let transport: Transport

    /// The latest release, for people
    public static let page = URL(string: "https://github.com/\(marSpaceRepository)/releases/latest").orDie()

    public init() {
        self.init { request, configuration in
            let session = URLSession(configuration: configuration)
            defer { session.finishTasksAndInvalidate() }
            return try await session.data(for: request, delegate: RequestLog())
        }
    }

    public init(transport: @escaping Transport) { self.transport = transport }

    /// Without cookies and cache
    public static func sessionConfiguration(_ check: Check) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = switch check {
            case .byItself: true
            case .now: false
        }
        return configuration
    }

    /// A request that tells nothing about the user or the Mac: the default `User-Agent` has the build of the app and the
    /// version of macOS, the default `Accept-Language` the languages of the user
    public static func request(_ url: URL, accept: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("MarSpace", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        return request
    }

    /// The latest release that isn't a draft or a prerelease
    public func latest(_ check: Check) async throws(ReleaseFeedError) -> Release {
        let url = URL(string: "https://api.github.com/repos/\(marSpaceRepository)/releases/latest").orDie()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport(Self.request(url, accept: "application/vnd.github+json"), Self.sessionConfiguration(check))
        } catch {
            throw .request(error.localizedDescription)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw .unreadableAnswer("not an HTTP answer") }
        guard status == 200 else { throw .httpStatus(status) }
        return try Self.release(from: data)
    }

    private static func release(from data: Data) throws(ReleaseFeedError) -> Release {
        struct Answer: Decodable {
            let tag_name: String
            let html_url: URL
            let assets: [Asset]

            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
                let size: Int
            }
        }
        let answer: Answer
        do {
            answer = try JSONDecoder().decode(Answer.self, from: data)
        } catch {
            throw .unreadableAnswer(String(describing: error))
        }
        guard let version = ReleaseVersion(tag: answer.tag_name) else {
            throw .unreadableAnswer("the tag '\(answer.tag_name)' isn't the one of a version")
        }
        let assets = answer.assets.compactMap { asset in
            ReleaseAsset.Kind(name: asset.name, version: version)
                .map { ReleaseAsset(kind: $0, name: asset.name, url: asset.browser_download_url, size: asset.size) }
        }
        // The disk image, if the release has both
        guard let asset = assets.first(where: { $0.kind != .legacyZip }) ?? assets.first else { throw .noAsset(version) }
        guard asset.url.scheme == "https" else { throw .unreadableAnswer("the download of \(asset.name) isn't https") }
        return Release(version: version, page: answer.html_url, asset: asset)
    }
}

/// How long the question took. A check by itself can wait for a network for hours before: that isn't counted
private final class RequestLog: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) { updateLogger.notice("check: waits for a network") }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let last = metrics.transactionMetrics.last, let start = last.requestStartDate, let end = last.responseEndDate else { return }
        let status = (last.response as? HTTPURLResponse)?.statusCode ?? 0
        updateLogger.notice("check: ms=\(Int(end.timeIntervalSince(start) * 1000)) status=\(status)")
    }
}
