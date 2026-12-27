import Common
import Foundation
import IOKit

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
        for leftover in attachedImages() where leftover.isLeftover(named: name) {
            // Somebody else can have given it back since, and another image can have its device
            guard let image = attachedImages().first(where: { $0.path == leftover.path }) else { continue }
            updateLogger.notice("\(image.path, privacy: .public) was left attached")
            await giveBack(image.device)
        }
    }

    struct AttachedImage {
        let path: String
        let owner: uid_t
        let device: String

        /// One that is in use has its file. The files of the other users can't be seen
        func isLeftover(named name: String) -> Bool {
            owner == getuid() && URL(filePath: path).lastPathComponent == name && !FileManager.default.fileExists(atPath: path)
        }
    }

    /// The images that macOS offers at this moment, of all programs and users. The registry of the kernel is asked, not `hdiutil info`: that one can break off in
    /// the middle, without an error, while another program attaches an image or gives one back, and it can have one that is already given back. Measured on macOS
    /// 27.2.1 on 2026-12-27, side by side: 20 of 437 lists didn't have an image that was attached the whole time, and the registry had it 3430 of 3430 times.
    ///
    /// The names of the properties aren't documented. They are those of the images that `hdiutil attach` attaches: the ones of `diskutil image attach` have others
    static func attachedImages() -> [AttachedImage] {
        var drives: io_iterator_t = 0
        let result = unsafe IOServiceGetMatchingServices(
            kIOMainPortDefault, [kIOProviderClassKey: "IOService", kIOPropertyExistsMatchKey: "image-path"] as NSDictionary, &drives,
        )
        guard result == KERN_SUCCESS else {
            updateLogger.error("no list of the attached images: \(result)")
            return []
        }
        defer { IOObjectRelease(drives) }
        var images: [AttachedImage] = []
        while case let drive = IOIteratorNext(drives), drive != IO_OBJECT_NULL {
            defer { IOObjectRelease(drive) }
            func property(_ name: String, _ options: Int = 0) -> CFTypeRef? {
                unsafe IORegistryEntrySearchCFProperty(drive, kIOServicePlane, name as CFString, nil, IOOptionBits(options))
            }
            // One that is just being attached has no disk yet
            guard let path = property("image-path") as? Data, let owner = property("owner-uid") as? uid_t,
                  let disk = property(kIOBSDNameKey, kIORegistryIterateRecursively) as? String else { continue }
            images.append(AttachedImage(path: String(decoding: path, as: UTF8.self), owner: owner, device: "/dev/\(disk)"))
        }
        return images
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
