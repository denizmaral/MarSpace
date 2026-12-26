import Common
import Foundation

public struct DiskImageError: Error, CustomStringConvertible {
    let command: String
    let end: ProcessEnd

    public var description: String { "hdiutil \(command) ended with \(end)" }
}

public enum DiskImage {
    /// The first mount of an image took 10.9 s (macOS checks it), any other 0.8 to 3.4 s, with the copy of the app
    private static let deadline: Duration = .seconds(120)

    /// Mounted for the duration of the body, read only. Finder doesn't show it
    ///
    /// - Parameter folder: an empty one
    public static func withMounted<T>(_ image: URL, at folder: URL, _ body: (URL) async throws -> T) async throws -> T {
        try await hdiutil("attach", "-nobrowse", "-readonly", "-mountpoint", folder.path, image.path)
        let result: T
        do {
            result = try await body(folder)
        } catch {
            try? await hdiutil("detach", "-force", folder.path)
            throw error
        }
        try await hdiutil("detach", folder.path)
        return result
    }

    private static func hdiutil(_ command: String, _ arguments: String...) async throws(DiskImageError) {
        let end = await Process.run(URL(filePath: "/usr/bin/hdiutil"), [command, "-quiet"] + arguments, deadline: deadline)
        if end != .exited(EXIT_SUCCESS) { throw DiskImageError(command: command, end: end) }
    }
}
