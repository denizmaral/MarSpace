import AppUpdate
import Foundation
import Synchronization
import Testing

struct ReleaseFeedTest {
    /// The fields that are read, of the answer of the releases API
    private static func answer(tag: String = "v0.0.8", assets: [String], scheme: String = "https") -> String {
        let assets = assets.map {
            """
            {"name": "\($0)", "size": 9168265, "browser_download_url": "\(scheme)://github.com/denizmaral/MarSpace/releases/download/\(tag)/\($0)"}
            """
        }
        return """
            {"tag_name": "\(tag)", "html_url": "https://github.com/denizmaral/MarSpace/releases/tag/\(tag)", "draft": false,
             "assets": [\(assets.joined(separator: ","))]}
            """
    }

    private static func feed(_ body: String, status: Int = 200) -> ReleaseFeed {
        ReleaseFeed { request, _ in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    @Test func theDiskImageSaysTheVersionAndTheMinimumMacOs() async throws {
        let assets = ["MarSpace-v0.0.8.zip", "MarSpace-v0.0.8-macos15.0.dmg", "MarSpace-v0.0.8.zip.sha256"]
        let release = try await Self.feed(Self.answer(assets: assets)).latest(.now)
        #expect(release.version == ReleaseVersion("0.0.8"))
        #expect(release.page.absoluteString == "https://github.com/denizmaral/MarSpace/releases/tag/v0.0.8")
        #expect(release.asset.name == "MarSpace-v0.0.8-macos15.0.dmg")
        #expect(release.asset.kind == .diskImage(minimumMacOS: try #require(MacOSVersion("15.0"))))
        #expect(release.asset.size == 9_168_265)
    }

    @Test func theZipOfTheFirstReleases() async throws {
        let release = try await Self.feed(Self.answer(tag: "v0.0.7", assets: ["MarSpace-v0.0.7.zip", "MarSpace-v0.0.7.zip.sha256"])).latest(.now)
        #expect(release.asset.kind == .legacyZip)
    }

    @Test func theNameOfTheDiskImage() throws {
        let version = try #require(ReleaseVersion("1.2.3"))
        let minimum = try #require(MacOSVersion("15.0"))
        let name = ReleaseAsset.diskImageName(version, minimumMacOS: minimum)
        #expect(name == "MarSpace-v1.2.3-macos15.0.dmg") // Installed versions read it: it's frozen
        #expect(ReleaseAsset.Kind(name: name, version: version) == .diskImage(minimumMacOS: minimum))
    }

    @Test func aReleaseWithoutTheApp() async throws {
        let feed = Self.feed(Self.answer(assets: ["MarSpace-v0.0.7.zip", "MarSpace-v0.0.8.dmg", "MarSpace-v0.0.8-macos.dmg"]))
        await #expect(throws: ReleaseFeedError.noAsset(try #require(ReleaseVersion("0.0.8")))) { _ = try await feed.latest(.now) }
    }

    @Test func anHttpError() async {
        await #expect(throws: ReleaseFeedError.httpStatus(403)) { _ = try await Self.feed("{}", status: 403).latest(.now) }
    }

    @Test(arguments: [
        "not JSON",
        "{}",
        answer(tag: "nightly", assets: []),
        answer(assets: ["MarSpace-v0.0.8-macos15.0.dmg"], scheme: "http"),
    ])
    func anAnswerThatCantBeRead(_ body: String) async {
        do {
            _ = try await Self.feed(body).latest(.now)
            Issue.record("no error")
        } catch {
            if case .unreadableAnswer = error {} else { Issue.record("\(error)") }
        }
    }

    @Test(arguments: [(ReleaseFeed.Check.byItself, true), (.now, false)])
    func onlyACheckByItselfWaitsForTheNetwork(_ check: ReleaseFeed.Check, _ waits: Bool) async {
        let configurations = Mutex<[Bool]>([])
        let feed = ReleaseFeed { _, configuration in
            configurations.withLock { $0.append(configuration.waitsForConnectivity) }
            throw URLError(.notConnectedToInternet)
        }
        await #expect(throws: ReleaseFeedError.self) { _ = try await feed.latest(check) }
        #expect(configurations.withLock { $0 } == [waits])
    }

    @Test func theRequestTellsNothingAboutTheMac() async throws {
        let sent = Mutex<[URLRequest]>([])
        let feed = ReleaseFeed { request, _ in
            sent.withLock { $0.append(request) }
            throw URLError(.notConnectedToInternet)
        }
        await #expect(throws: ReleaseFeedError.self) { _ = try await feed.latest(.now) }
        let request = try #require(sent.withLock { $0 }.first)
        #expect(request.url?.absoluteString == "https://api.github.com/repos/denizmaral/MarSpace/releases/latest")
        #expect(request.allHTTPHeaderFields == ["Accept": "application/vnd.github+json", "User-Agent": "MarSpace", "Accept-Language": "en"])
    }
}
