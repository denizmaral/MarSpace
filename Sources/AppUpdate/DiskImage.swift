import Common
import Foundation
import IOKit

public struct DiskImageError: Error, CustomStringConvertible {
    let command: String
    let end: ProcessEnd

    public var description: String { "hdiutil \(command) ended with \(end)" }
}

struct RegistryError: Error, CustomStringConvertible {
    let code: kern_return_t

    var description: String { "the registry of the kernel can't be read (\(code))" }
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
        let name = image.lastPathComponent
        await giveBackLeftovers(named: name)
        let devices: [String]
        do {
            devices = try await attach(image, at: folder)
        } catch {
            await giveBack(mountedAt: folder) // An attach that was stopped can have mounted it before
            throw error
        }
        let attached = justAttached(devices, named: name, attachedImages)
        defer {
            if let attached { await giveBack(attached) } else { await giveBack(mountedAt: folder) }
        }
        return try await body(folder)
    }

    /// The images with this name that macOS still has, although their files are gone: it was busy when they were given back, or MarSpace quit before that and
    /// macOS has emptied the folder since. Without this they would add up until the Mac restarts, each with the space of its file
    private static func giveBackLeftovers(named name: String) async {
        do {
            for leftover in try attachedImages() where leftover.isLeftover(named: name) {
                updateLogger.notice("\(leftover.path, privacy: .public) was left attached")
                await giveBack(leftover)
            }
        } catch {
            updateLogger.error("no list of the attached images: \(error, privacy: .public)")
        }
    }

    /// The image that was attached a moment ago, as ``giveBackLeftovers(named:)`` would find it. It's certainly attached: if it isn't found, the registry isn't
    /// what this code takes it for, and without the error in the log that would look as if nothing was ever left
    ///
    /// - Parameter devices: what the attach named
    static func justAttached(_ devices: [String], named name: String, _ images: () throws(RegistryError) -> [AttachedImage]) -> AttachedImage? {
        do throws(RegistryError) {
            if let image = try images().first(where: { devices.contains($0.device) && $0.isOwn(named: name) }) { return image }
            updateLogger.error("\(name, privacy: .public) is attached, but not found in the registry: if it's left attached, no update will give it back")
        } catch {
            updateLogger.error("\(name, privacy: .public) is attached, but \(error, privacy: .public)")
        }
        return nil
    }

    struct AttachedImage {
        /// Of this one time that the image is attached: no other one ever has it. The device goes to the next image as soon as this one is given back
        let id: UInt64
        let path: String
        let owner: uid_t
        let device: String

        /// The files of the other users can't be seen
        func isOwn(named name: String) -> Bool { owner == getuid() && URL(filePath: path).lastPathComponent == name }

        /// One that is in use has its file
        func isLeftover(named name: String) -> Bool { isOwn(named: name) && !FileManager.default.fileExists(atPath: path) }

        /// nil: it's given back
        func device(in images: [AttachedImage]) -> String? { images.first { $0.id == id }?.device }
    }

    /// The images that macOS offers at this moment, of all programs and users. The registry of the kernel is asked, not `hdiutil info`: that one can break off in
    /// the middle, without an error, while another program attaches an image or gives one back, and it can have one that is already given back.
    ///
    /// The names of the class and its properties aren't documented: "Failure cases" in `dev-docs/auto-update.md`
    static func attachedImages() throws(RegistryError) -> [AttachedImage] {
        var drives: io_iterator_t = 0
        let result = unsafe IOServiceGetMatchingServices(kIOMainPortDefault, [kIOProviderClassKey: "IOHDIXHDDrive"] as NSDictionary, &drives)
        guard result == KERN_SUCCESS else { throw RegistryError(code: result) }
        defer { IOObjectRelease(drives) }
        var images: [AttachedImage] = []
        while case let drive = IOIteratorNext(drives), drive != IO_OBJECT_NULL {
            defer { IOObjectRelease(drive) }
            func property(_ name: String, _ options: Int = 0) -> CFTypeRef? {
                unsafe IORegistryEntrySearchCFProperty(drive, kIOServicePlane, name as CFString, nil, IOOptionBits(options))
            }
            guard let disk = property(kIOBSDNameKey, kIORegistryIterateRecursively) as? String else { continue } // Just being attached, or given back
            var id: UInt64 = 0
            guard unsafe IORegistryEntryGetRegistryEntryID(drive, &id) == KERN_SUCCESS,
                  let path = property("image-path") as? Data, let owner = property("owner-uid") as? uid_t
            else {
                updateLogger.error("the image of \(disk, privacy: .public) can't be read in the registry")
                continue
            }
            images.append(AttachedImage(id: id, path: String(decoding: path, as: UTF8.self), owner: owner, device: "/dev/\(disk)"))
        }
        return images
    }

    /// A device of an image
    private struct Entity: Decodable {
        enum CodingKeys: String, CodingKey { case device = "dev-entry" }
        let device: String
    }

    /// - Returns: the devices of the image
    private static func attach(_ image: URL, at folder: URL) async throws -> [String] {
        struct Attached: Decodable {
            enum CodingKeys: String, CodingKey { case entities = "system-entities" }
            let entities: [Entity]
        }
        return try await answer(Attached.self, "attach", "-nobrowse", "-readonly", "-mountpoint", folder.path, image.path).entities.map(\.device)
    }

    private static func giveBack(_ image: AttachedImage) async {
        await giveBack(image.path, device: { () throws(RegistryError) in image.device(in: try attachedImages()) }, detach: detach)
    }

    /// For an image that isn't known by its registry entry: its folder is the caller's own, so nothing else is mounted there. A device that was remembered could be
    /// another image's by now. macOS doesn't find an image by the folder that is unmounted, but still attached
    private static func giveBack(mountedAt folder: URL) async {
        await giveBack(folder.path, device: { () throws(RegistryError) in isMounted(folder) ? folder.path : nil }, detach: detach)
    }

    /// The body is done with it, and nobody can have written into it: another program that has a file of it open, or looks at every new volume (Spotlight,
    /// the service of Xcode's simulators), doesn't keep it. One that has the device itself open does, for as long as it has
    ///
    /// - Parameter device: where the image is at this moment, nil if it's gone. It's asked before each try: a detach that is refused takes a while, and what is there
    ///   afterwards can be another program's
    static func giveBack(
        _ image: String,
        device: () throws(RegistryError) -> String?,
        detach: (_ device: String, _ byForce: Bool) async throws(DiskImageError) -> Void,
    ) async {
        do throws(RegistryError) {
            for byForce in [false, true] {
                guard let device = try device() else { return }
                do throws(DiskImageError) {
                    return try await detach(device, byForce)
                } catch {
                    updateLogger.notice("\(image, privacy: .public) isn't detached from \(device, privacy: .public), byForce=\(byForce): \(error, privacy: .public)")
                }
            }
            if try device() != nil { updateLogger.error("\(image, privacy: .public) stays attached") }
        } catch {
            updateLogger.error("\(image, privacy: .public) can stay attached: \(error, privacy: .public)")
        }
    }

    private static func detach(_ device: String, byForce: Bool) async throws(DiskImageError) {
        try await hdiutil("detach", (byForce ? ["-force"] : []) + [device])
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
