import Common
import Foundation

private let appExecutable = "Contents/MacOS/MarSpace"

/// What a release is made of. For older versions of macOS the compiler adds libraries of its own: this list and the ones below are those of
/// `MACOS_MIN_DEPLOYMENT_TARGET`
let bundleLayout: Set<String> = [
    "Contents",
    "Contents/_CodeSignature",
    "Contents/_CodeSignature/CodeResources",
    "Contents/MacOS",
    appExecutable,
    cliFolderInBundle,
    cliPathInBundle,
    formerCliPathInBundle,
    "Contents/Resources",
    "Contents/Resources/AppIcon.icns",
    "Contents/Resources/Assets.car",
    "Contents/Info.plist",
    "Contents/PkgInfo",
]

/// The libraries that the binaries link, without those of /usr/lib/swift, which differ from one Xcode to another. A new one
/// is a new dependency: it's added here on purpose
private let appLibraries: Set<String> = cliLibraries.union([
    "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/ApplicationServices",
    "/System/Library/Frameworks/Carbon.framework/Versions/A/Carbon",
    "/System/Library/Frameworks/ColorSync.framework/Versions/A/ColorSync",
    "/System/Library/Frameworks/Combine.framework/Versions/A/Combine",
    "/System/Library/Frameworks/CoreAudio.framework/Versions/A/CoreAudio",
    "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
    "/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics",
    "/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices",
    "/System/Library/Frameworks/CoreTransferable.framework/Versions/A/CoreTransferable",
    "/System/Library/Frameworks/CryptoKit.framework/Versions/A/CryptoKit",
    "/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit",
    "/System/Library/Frameworks/Network.framework/Versions/A/Network",
    "/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore",
    "/System/Library/Frameworks/Security.framework/Versions/A/Security",
    "/System/Library/Frameworks/ServiceManagement.framework/Versions/A/ServiceManagement",
    "/System/Library/Frameworks/SwiftUI.framework/Versions/A/SwiftUI",
    "/System/Library/Frameworks/UserNotifications.framework/Versions/A/UserNotifications",
])
private let cliLibraries: Set<String> = [
    "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
    "/usr/lib/libobjc.A.dylib",
    "/usr/lib/libSystem.B.dylib",
    "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
    "/usr/lib/libc++.1.dylib",
]

func validate(_ app: URL, commit: String) throws {
    try validateLayout(app)
    let binaries = [
        (appExecutable, appLibraries, ["/usr/lib/swift", "@executable_path/../Frameworks"]),
        (cliPathInBundle, cliLibraries, ["/usr/lib/swift", "@loader_path"]),
    ]
    for (path, libraries, rpaths) in binaries {
        let binary = app.appending(path: path)
        let found = Set(try output(["lipo", "-archs", binary.path]).split(separator: " ").map(String.init))
        try require(found, equals: Set(architectures), "the architectures of \(path)")
        for architecture in architectures {
            let objdump = ["xcrun", "objdump", "--macho", "--no-leading-headers", "--arch", architecture]
            try require(
                Set(try output(objdump + ["--rpaths", binary.path]).split(separator: "\n").map(String.init)),
                equals: Set(rpaths),
                "the rpaths of \(path) (\(architecture))",
            )
            try require(
                linkedLibraries(try output(objdump + ["--dylibs-used", binary.path])),
                equals: libraries,
                "the libraries of \(path) (\(architecture))",
            )
        }
        guard try Data(contentsOf: binary).contains(Data(commit.utf8)) else {
            throw ReleaseError.invalidBuild("\(path) doesn't contain the commit \(commit)")
        }
    }
    try run(["codesign", "--verify", "--deep", "--strict", app.path])
}

func validateLayout(_ app: URL) throws {
    // Paths relative to the bundle, links not followed
    let found = Set(try FileManager.default.subpathsOfDirectory(atPath: app.path))
    try require(found, equals: bundleLayout, "the content of \(app.lastPathComponent)")
    // An error of the function: it isn't a link at all, e.g. a copy of the tool
    guard (try? FileManager.default.destinationOfSymbolicLink(atPath: app.appending(path: formerCliPathInBundle).path)) == cliName else {
        throw ReleaseError.invalidBuild("\(formerCliPathInBundle) isn't a link to \(cliName)")
    }
}

/// The libraries of `objdump --dylibs-used`, without the Swift ones
func linkedLibraries(_ objdumpOutput: String) -> Set<String> {
    Set(objdumpOutput.split(separator: "\n").compactMap { line in
        let library = line.trimmingCharacters(in: .whitespaces).prefix { $0 != " " }
        return library.hasPrefix("/usr/lib/swift/") || library.isEmpty ? nil : String(library)
    })
}

private func require(_ found: Set<String>, equals expected: Set<String>, _ what: String) throws(ReleaseError) {
    if found == expected { return }
    let missing = expected.subtracting(found).sorted().map { "  missing: \($0)" }
    let unexpected = found.subtracting(expected).sorted().map { "  unexpected: \($0)" }
    throw .invalidBuild((["\(what):"] + missing + unexpected).joined(separator: "\n"))
}
