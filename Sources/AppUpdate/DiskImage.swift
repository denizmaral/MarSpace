import Common
import Foundation

public struct DiskImageError: Error, CustomStringConvertible {
    let command: String
    let end: ProcessEnd

    public var description: String { "hdiutil \(command) ended with \(end)" }
}

public enum DiskImage {
    /// For a command that hangs: more than ten times the slowest that was measured. The first mount of an image took 10.9 s, with the copy of the
    /// app (macOS checks it), and a forced unmount 9.3 s
    private static let deadline: Duration = .seconds(120)

    /// Mounted for the duration of the body, read only. Finder doesn't show it. Afterwards macOS doesn't have it anymore, whatever fails
    ///
    /// - Parameter folder: an empty one
    public static func withMounted<T>(_ image: URL, at folder: URL, _ body: (URL) async throws -> T) async throws -> T {
        var attached: String?
        let result: T
        do {
            attached = try await attach(image, at: folder)
            result = try await body(folder)
        } catch {
            // An attach that was stopped can have mounted it before
            if let attached = attached ?? (isMounted(folder) ? folder.path : nil) {
                do throws(DiskImageError) {
                    try await detach(attached)
                } catch {
                    updateLogger.error("\(image.path, privacy: .public) stays attached: \(error, privacy: .public)")
                }
            }
            throw error
        }
        if let attached { try await detach(attached) }
        return result
    }

    /// - Returns: a device of the image. ``detach(_:)`` finds the image by it also when it isn't mounted anymore, but not by the folder then
    private static func attach(_ image: URL, at folder: URL) async throws -> String {
        struct Attached: Decodable {
            struct Entity: Decodable {
                enum CodingKeys: String, CodingKey { case device = "dev-entry" }
                let device: String
            }

            enum CodingKeys: String, CodingKey { case entities = "system-entities" }
            let entities: [Entity]
        }
        let output = Pipe()
        try await hdiutil("attach", "-plist", "-nobrowse", "-readonly", "-mountpoint", folder.path, image.path, output: output)
        let attached = try PropertyListDecoder().decode(Attached.self, from: output.fileHandleForReading.availableData)
        guard let device = attached.entities.first?.device else { throw CocoaError(.propertyListReadCorrupt) }
        return device
    }

    /// The body is done with it, and nobody can have written into it: another program that has a file of it open, or looks at every new volume (Spotlight,
    /// the service of Xcode's simulators), doesn't keep it. macOS would say nothing, and have it until the Mac restarts
    private static func detach(_ attached: String) async throws(DiskImageError) {
        do throws(DiskImageError) {
            try await hdiutil("detach", attached)
        } catch {
            updateLogger.notice("\(attached, privacy: .public) is in use: \(error, privacy: .public)")
            try await hdiutil("detach", "-force", attached)
        }
    }

    private static func isMounted(_ folder: URL) -> Bool {
        (try? URL(filePath: folder.path).resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true
    }

    /// Deprecated in macOS 27. Why the app keeps it for now, and what a user would see without it: "Failure cases" in `dev-docs/auto-update.md`
    private static func hdiutil(_ command: String, _ arguments: String..., output: Pipe? = nil) async throws(DiskImageError) {
        // Quiet, it doesn't write the answer that is asked for either
        let end = await Process.run(URL(filePath: "/usr/bin/hdiutil"), [command] + (output == nil ? ["-quiet"] : []) + arguments, output: output, deadline: deadline)
        if end != .exited(EXIT_SUCCESS) { throw DiskImageError(command: command, end: end) }
    }
}
