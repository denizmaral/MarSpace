import Common
import Foundation

struct BuildPlan {
    var codesignIdentity: String
    var version: String
    var timestamp: Timestamp

    /// A secure timestamp is from Apple's server, which may not serve a certificate that Apple didn't issue (the
    /// self-signed one that build uses by default): only publish asks for it
    enum Timestamp { case asCodesignDoes, secure }
}

extension BuildOptions {
    func plan(of repository: Repository) throws -> BuildPlan {
        BuildPlan(codesignIdentity: codesignIdentity, version: try version ?? repository.version(), timestamp: .asCodesignDoes)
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
        print("\(app.path): \(plan.version), \(try output(["du", "-sh", app.path]).prefix { $0 != "\t" })")
        return app
    }

    private func buildCli(buildInfo: URL) throws -> URL {
        // The toolchain of .swift-version, like the scripts of the repository
        let swiftBuild = ["swiftly", "run", "swift", "build", "-c", "release", "--arch", "arm64", "--arch", "x86_64", "--product", cliName]
        let linkerFlags = ["-sectcreate", "__TEXT", "__aero_build", buildInfo.path].flatMap { ["-Xlinker", $0] }
        try run(swiftBuild + ["-Xswiftc", "-warnings-as-errors"] + linkerFlags, in: root)
        return URL(filePath: try output(swiftBuild + ["--show-bin-path"], in: root)).appending(path: cliName)
    }

    private func buildApp(_ plan: BuildPlan, buildInfo: URL) throws -> URL {
        let xcode = root.appending(path: "xcode")
        let log = release.appending(path: "xcodebuild.log")
        print("    log: \(log.path)")
        try run([
            "xcrun", "xcodebuild", "clean", "build",
            "-scheme", "AeroSpace",
            "-destination", "generic/platform=macOS",
            "-configuration", "Release",
            "-derivedDataPath", ".xcode-build",
            "MARKETING_VERSION=\(plan.version)",
            "AEROSPACE_CODE_SIGN_IDENTITY=\(plan.codesignIdentity)",
            "AEROSPACE_BUILD_INFO_LDFLAGS=-sectcreate __TEXT __aero_build \(buildInfo.path)",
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
        try sign(app, plan)
    }

    /// Signs what is in the bundle before the bundle, which seals it
    private func sign(_ app: URL, _ plan: BuildPlan) throws {
        let frameworks = app.appending(path: "Contents/Frameworks")
        for library in try FileManager.default.contentsOfDirectory(at: frameworks, includingPropertiesForKeys: nil) {
            try codesign(library, plan.codesignIdentity, plan.timestamp, ["--preserve-metadata=identifier"])
        }
        try codesign(app.appending(path: cliPathInBundle), plan.codesignIdentity, plan.timestamp, ["--identifier", cliName])
        try codesign(app, plan.codesignIdentity, plan.timestamp, ["--preserve-metadata=identifier,entitlements"])
    }
}

func codesign(_ url: URL, _ identity: String, _ timestamp: BuildPlan.Timestamp, _ options: [String]) throws {
    let timestampOptions = switch timestamp {
        case .asCodesignDoes: [String]()
        case .secure: ["--timestamp"]
    }
    try run(["codesign", "--force", "--sign", identity] + timestampOptions + options + [url.path])
}

func marketingVersion(projectYml: String) throws(ReleaseError) -> String {
    let key = "MARKETING_VERSION:"
    let line = projectYml.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix(key) }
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
