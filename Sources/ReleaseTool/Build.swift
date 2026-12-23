import Common
import Foundation

/// The architectures of the released binaries
let architectures = ["arm64", "x86_64"]

/// The arguments of `ld` that put the file into the section that the binaries read their version from
func buildInfoLinkerArguments(_ file: URL) -> [String] {
    ["-sectcreate", buildInfoSegment, buildInfoSection, file.path]
}

struct BuildPlan {
    var codesignIdentity: String
    var version: String
    var signing: Signing
}

enum Signing {
    /// For this Mac, with any identity
    case local
    /// What notarization asks for: the hardened runtime and a timestamp from Apple's server. Not for every identity: the
    /// server may not serve a certificate that Apple didn't issue, and an app with the hardened runtime loads its own
    /// library only if both have the same team, which a self-signed certificate doesn't have
    case release
}

extension BuildOptions {
    func plan(of repository: Repository) throws -> BuildPlan {
        BuildPlan(codesignIdentity: codesignIdentity, version: try version ?? repository.version(), signing: .local)
    }
}

struct Repository {
    let root: URL

    init(at root: URL) throws(ReleaseError) {
        guard FileManager.default.fileExists(atPath: root.appending(path: "xcode/project.yml").path) else {
            throw .notTheRepository(root.path)
        }
        // A folder url: relative paths are resolved against it
        self.root = URL(filePath: root.path, directoryHint: .isDirectory)
    }

    var release: URL { root.appending(path: ".release") }

    /// The version of the app. One place: xcode/project.yml
    func version() throws -> String {
        try marketingVersion(projectYml: String(contentsOf: root.appending(path: "xcode/project.yml"), encoding: .utf8))
    }

    func git(_ arguments: String...) throws -> String { try output(["git"] + arguments, in: root) }

    func requireCleanTree() throws {
        let changes = try git("status", "--porcelain")
        if !changes.isEmpty { throw ReleaseError.dirtyTree(changes) }
    }

    /// - Returns: the app bundle, built, signed and validated
    func build(_ plan: BuildPlan) async throws -> URL {
        try await step("Generated files") {
            try run(["./generate.sh"], in: root)
            try requireCleanTree()
        }
        let commit = try git("rev-parse", "HEAD")
        let buildInfo = root.appending(path: ".build-info.txt")
        // Read by Sources/Common/buildInfo.swift
        try "\(plan.version)\n\(commit)\n\(try git("rev-parse", "--short", "HEAD"))\n".write(to: buildInfo, atomically: true, encoding: .utf8)

        let cli = try await step("The \(cliName) tool") { try buildCli(buildInfo: buildInfo) }

        try? FileManager.default.removeItem(at: release)
        try FileManager.default.createDirectory(at: release, withIntermediateDirectories: false)
        let app = try await step("The app") { try buildApp(plan, buildInfo: buildInfo) }

        try await step("Assembly and signature") { try assemble(app, cli: cli, plan) }
        try await step("Validation") { try validate(app, commit: commit) }
        say("\(app.path): \(plan.version), \(try output(["du", "-sh", app.path]).prefix { $0 != "\t" })")
        return app
    }

    private func buildCli(buildInfo: URL) throws -> URL {
        // The toolchain of .swift-version, like the scripts of the repository
        let swiftBuild = ["swiftly", "run", "swift", "build", "-c", "release", "--product", cliName]
            + architectures.flatMap { ["--arch", $0] }
        let linkerFlags = buildInfoLinkerArguments(buildInfo).flatMap { ["-Xlinker", $0] }
        try run(swiftBuild + ["-Xswiftc", "-warnings-as-errors"] + linkerFlags, in: root)
        return URL(filePath: try output(swiftBuild + ["--show-bin-path"], in: root)).appending(path: cliName)
    }

    private func buildApp(_ plan: BuildPlan, buildInfo: URL) throws -> URL {
        let xcode = root.appending(path: "xcode")
        let log = release.appending(path: "xcodebuild.log")
        say("    log: \(log.path)")
        try run([
            "xcrun", "xcodebuild", "clean", "build",
            "-scheme", "AeroSpace",
            "-destination", "generic/platform=macOS",
            "-configuration", "Release",
            "-derivedDataPath", ".xcode-build",
            "MARKETING_VERSION=\(plan.version)",
            // Ad hoc: everything is signed again, once the bundle is complete
            "AEROSPACE_CODE_SIGN_IDENTITY=-",
            "AEROSPACE_BUILD_INFO_LDFLAGS=\(buildInfoLinkerArguments(buildInfo).joined(separator: " "))",
        ], in: xcode, log: log)
        let app = release.appending(path: appBundleName)
        try run(["ditto", xcode.appending(path: ".xcode-build/Build/Products/Release/\(appBundleName)").path, app.path])
        return app
    }

    private func assemble(_ app: URL, cli: URL, _ plan: BuildPlan) throws {
        let bundledCli = app.appending(path: cliPathInBundle)
        try FileManager.default.createDirectory(at: bundledCli.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: cli, to: bundledCli)
        // Binary reproducibility: strip non-portable rpaths
        // https://github.com/swiftlang/swift-package-manager/issues/10760
        for rpath in nonPortableRpaths(try output(["xcrun", "objdump", "--macho", "--rpaths", "--no-leading-headers", "--arch", "all", bundledCli.path])) {
            try run(["install_name_tool", "-delete_rpath", rpath, bundledCli.path])
        }
        try sign(app, plan.codesignIdentity, plan.signing, entitlements: root.appending(path: "resources/AeroSpace.entitlements"))
    }
}

/// Signs what is in the bundle before the bundle, which seals it
///
/// - Parameter entitlements: of the app. Those that Xcode gave it aren't kept: they may have `get-task-allow`
func sign(_ app: URL, _ identity: String, _ signing: Signing, entitlements: URL) throws {
    let frameworks = app.appending(path: "Contents/Frameworks")
    if FileManager.default.fileExists(atPath: frameworks.path) {
        for library in try FileManager.default.contentsOfDirectory(at: frameworks, includingPropertiesForKeys: nil) {
            try codesign(library, identity, signing, ["--preserve-metadata=identifier"])
        }
    }
    try codesign(app.appending(path: cliPathInBundle), identity, signing, ["--identifier", cliName])
    try codesign(app, identity, signing, ["--entitlements", entitlements.path])
}

func codesign(_ url: URL, _ identity: String, _ signing: Signing, _ options: [String]) throws {
    let signingOptions = switch signing {
        case .local: [String]()
        case .release: ["--options", "runtime", "--timestamp"]
    }
    try run(["codesign", "--force", "--sign", identity] + signingOptions + options + [url.path])
}

func marketingVersion(projectYml: String) throws(ReleaseError) -> String {
    let key = "MARKETING_VERSION:"
    let line = projectYml.split(separator: "\n").lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix(key) }
    guard let version = line?.dropFirst(key.count).trimmingCharacters(in: .whitespaces), !version.isEmpty else {
        throw .invalidBuild("xcode/project.yml has no MARKETING_VERSION")
    }
    return version
}

/// The rpaths, of those that objdump lists, that are of the Mac that built the binary
func nonPortableRpaths(_ objdumpOutput: String) -> [String] {
    Set(objdumpOutput.split(separator: "\n").map(String.init))
        .filter { !$0.hasPrefix("@") && $0 != "/usr/lib/swift" && !$0.hasSuffix(":") }
        .sorted()
}
