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

    /// Mounted for the duration of the body, read only. Finder doesn't show it. Afterwards macOS gets it back, also when the body fails. If macOS is busy with it
    /// then, it keeps the image, which is no failure of what the body did: who mounts the next one gives it back
    ///
    /// - Parameter image: its file has a name of the caller's own, always the same. What was left is found by it, and an image that the user mounts isn't
    /// - Parameter folder: an empty one
    public static func withMounted<T>(_ image: URL, at folder: URL, _ body: (URL) async throws -> T) async throws -> T {
        await giveBackLeftovers(named: image.lastPathComponent)
        let attached: String
        do {
            attached = try await attach(image, at: folder)
        } catch {
            if isMounted(folder) { await giveBack(folder.path) } // An attach that was stopped can have mounted it before
            throw error
        }
        defer { await giveBack(attached) }
        return try await body(folder)
    }

    /// The images with this name that macOS still has, although their files are gone: it was busy when they were given back, or MarSpace quit before that and
    /// macOS has emptied the folder since. Without this they would add up until the Mac restarts, each with the space of its file
    private static func giveBackLeftovers(named name: String) async {
        struct Info: Decodable {
            struct Image: Decodable {
                enum CodingKeys: String, CodingKey { case path = "image-path", owner = "owner-uid", entities = "system-entities" }
                let path: String
                let owner: uid_t
                let entities: [Entity]
            }

            let images: [Image]
        }
        do {
            // The files of the other users can't be seen
            for image in try await answer(Info.self, "info").images where image.owner == getuid() && URL(filePath: image.path).lastPathComponent == name {
                // One that is in use has its file
                guard !FileManager.default.fileExists(atPath: image.path), let device = image.entities.first?.device else { continue }
                updateLogger.notice("\(image.path, privacy: .public) was left attached")
                await giveBack(device)
            }
        } catch {
            updateLogger.error("no list of the attached images: \(error, privacy: .public)")
        }
    }

    /// A device of an image
    private struct Entity: Decodable {
        enum CodingKeys: String, CodingKey { case device = "dev-entry" }
        let device: String
    }

    /// - Returns: a device of the image. ``giveBack(_:)`` finds the image by it also when it isn't mounted anymore, but not by the folder then
    private static func attach(_ image: URL, at folder: URL) async throws -> String {
        struct Attached: Decodable {
            enum CodingKeys: String, CodingKey { case entities = "system-entities" }
            let entities: [Entity]
        }
        let attached = try await answer(Attached.self, "attach", "-nobrowse", "-readonly", "-mountpoint", folder.path, image.path)
        guard let device = attached.entities.first?.device else { throw CocoaError(.propertyListReadCorrupt) }
        return device
    }

    /// The body is done with it, and nobody can have written into it: another program that has a file of it open, or looks at every new volume (Spotlight,
    /// the service of Xcode's simulators), doesn't keep it. One that has the device itself open does, for as long as it has
    ///
    /// - Parameter attached: a device of the image, or the folder where it's mounted
    private static func giveBack(_ attached: String) async {
        do throws(DiskImageError) {
            do throws(DiskImageError) {
                try await hdiutil("detach", [attached])
            } catch {
                updateLogger.notice("\(attached, privacy: .public) is in use: \(error, privacy: .public)")
                try await hdiutil("detach", ["-force", attached])
            }
        } catch {
            updateLogger.error("\(attached, privacy: .public) stays attached: \(error, privacy: .public)")
        }
    }

    private static func isMounted(_ folder: URL) -> Bool {
        (try? URL(filePath: folder.path).resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true
    }

    private static func answer<Answer: Decodable>(_: Answer.Type, _ command: String, _ arguments: String...) async throws -> Answer {
        let output = try ProcessOutput()
        try await hdiutil(command, ["-plist"] + arguments, output)
        return try PropertyListDecoder().decode(Answer.self, from: output.read())
    }

    /// Deprecated in macOS 27. Why the app keeps it for now, and what a user would see without it: "Failure cases" in `dev-docs/auto-update.md`
    private static func hdiutil(_ command: String, _ arguments: [String], _ output: ProcessOutput? = nil) async throws(DiskImageError) {
        // Quiet, it doesn't write the answer that is asked for either
        let end = await Process.run(URL(filePath: "/usr/bin/hdiutil"), [command] + (output == nil ? ["-quiet"] : []) + arguments, output: output, deadline: deadline)
        if end != .exited(EXIT_SUCCESS) { throw DiskImageError(command: command, end: end) }
    }
}
