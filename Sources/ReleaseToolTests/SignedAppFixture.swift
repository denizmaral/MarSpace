import Common
import Foundation
@testable import ReleaseTool

/// Folders and ad hoc signed apps for the tests
struct Fixture {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ReleaseToolTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    /// An empty one, with a name that nothing else has
    func newFolder() throws -> URL {
        let new = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: false)
        return new
    }

    func write(_ content: String, _ path: String) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: file, atomically: true, encoding: .utf8)
    }

    /// A small app bundle in a folder of its own
    ///
    /// - Parameter requirement: what the app requires of its updates. nil: the one that codesign gives an ad hoc signature
    ///   (the hash of this very build)
    func app(_ name: String, identifier: String, version: String = "1.0.0", minimumMacOS: String = "15.0", requirement: String? = nil) throws -> URL {
        let app = folder.appending(path: "\(name)/\(appBundleName)")
        try write(
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict>
                <key>CFBundleIdentifier</key><string>\(identifier)</string>
                <key>CFBundleExecutable</key><string>MarSpace</string>
                <key>CFBundlePackageType</key><string>APPL</string>
                <key>CFBundleShortVersionString</key><string>\(version)</string>
                <key>LSMinimumSystemVersion</key><string>\(minimumMacOS)</string>
            </dict></plist>
            """,
            "\(name)/\(appBundleName)/Contents/Info.plist",
        )
        try write("resource", "\(name)/\(appBundleName)/Contents/Resources/file")
        for executable in ["Contents/MacOS/MarSpace", cliPathInBundle] {
            let file = app.appending(path: executable)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: file)
        }
        try linkFormerCliName(in: app)
        try codesign(app.appending(path: cliPathInBundle), "-", .local, ["--identifier", cliName])
        let requirements = requirement.map { ["--requirements", "=designated => \($0)"] } ?? []
        try codesign(app, "-", .local, ["--identifier", identifier] + requirements)
        return app
    }
}
