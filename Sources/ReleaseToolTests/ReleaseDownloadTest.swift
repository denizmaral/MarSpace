@testable import AppUpdate
import Foundation
import Synchronization
import Testing

struct ReleaseDownloadTest {
    private static let version = ReleaseVersion("1.2.3")!
    private static let name = "MarSpace-v1.2.3-macos15.0.dmg"

    private func download(
        _ answer: DownloadServer.Answer, size: Int? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in },
    ) async throws -> (content: Data?, files: [String], error: ReleaseDownloadError?) {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let (release, configuration) = try DownloadServer.release(Self.version, answer, name: Self.name, size: size)
        var content: Data?
        var failure: ReleaseDownloadError?
        do throws(ReleaseDownloadError) {
            let file = try await release.asset.download(into: fixture.folder, as: Self.name, configuration, progress: progress)
            content = try? Data(contentsOf: file)
        } catch {
            failure = error
        }
        return (content, try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path), failure)
    }

    @Test func theFileOfTheRelease() async throws {
        let result = try await download(.init(parts: [Data("one".utf8), Data("two".utf8)]))
        #expect(result.content == Data("onetwo".utf8))
        #expect(result.files == [Self.name])
    }

    @Test func aPageInsteadOfTheFileIsNotKept() async throws {
        let result = try await download(.init(status: 404, parts: [Data("Not Found".utf8)]))
        #expect(result.error == .httpStatus(404))
        #expect(result.files == [])
    }

    /// More bytes than the release says, or fewer
    @Test(arguments: [2, 7]) func aFileOfAnotherSizeIsNotKept(declared: Int) async throws {
        let result = try await download(.init(parts: [Data("onetwo".utf8)]), size: declared)
        #expect(result.error == .size(received: 6, declared: declared))
        #expect(result.files == [])
    }

    @Test func theProgressGoesUpToTheWholeFile() async throws {
        let parts = Mutex<[Double]>([])
        let result = try await download(.init(parts: Array(repeating: Data(count: 100_000), count: 10))) { part in parts.withLock { $0.append(part) } }
        #expect(result.error == nil)
        let seen = parts.withLock { $0 }
        #expect(seen.last == 1)
        #expect(seen == seen.sorted())
    }
}
