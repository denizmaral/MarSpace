import Foundation

/// Runs a command, found in the `PATH`, and waits for its end
///
/// - Parameter log: the output goes into this file instead of the terminal
func run(_ command: [String], in directory: URL? = nil, log: URL? = nil) throws {
    let process = process(command, in: directory)
    if let log {
        try Data().write(to: log)
        let file = try FileHandle(forWritingTo: log)
        process.standardOutput = file
        process.standardError = file
    }
    try process.run()
    process.waitUntilExit()
    try check(process, command)
}

/// Like ``run(_:in:log:)``, and returns what the command writes to its standard output
func output(_ command: [String], in directory: URL? = nil) throws -> String {
    let process = process(command, in: directory)
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let data = try pipe.fileHandleForReading.readToEnd() ?? Data() // Before the wait: a full pipe would block the command
    process.waitUntilExit()
    try check(process, command)
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
}

private func process(_ command: [String], in directory: URL?) -> Process {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = command
    if let directory { process.currentDirectoryURL = directory }
    return process
}

private func check(_ process: Process, _ command: [String]) throws(ReleaseError) {
    if process.terminationReason != .exit || process.terminationStatus != 0 {
        throw .commandFailed(command: command.joined(separator: " "), status: process.terminationStatus)
    }
}

/// Runs a step of a release and says how long it took
func step<T>(_ name: String, _ body: () async throws -> T) async rethrows -> T {
    print("==> \(name)")
    let start = ContinuousClock.now
    let result = try await body()
    print("    \(name): \((ContinuousClock.now - start).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))))")
    return result
}

/// A new folder for the duration of the body
func withTemporaryFolder<T>(_ body: (URL) async throws -> T) async throws -> T {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ReleaseTool-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    return try await body(folder)
}
