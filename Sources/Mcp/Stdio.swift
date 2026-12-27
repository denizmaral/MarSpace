import Common
import Darwin
import Foundation

/// Serves the program that started this process, until it closes our input or doesn't read our output anymore.
///
/// It waits in `read`, on the main thread, as `cat` does: nothing else of `marspace mcp` runs there. The calls run on the threads of Swift's tasks, and macOS
/// tells them on every thread whether MarSpace is running. A queue or a stream for the input would be 12 to 14 symbols more that dyld looks up at every start of `marspace`,
/// for any command, 15,000 instructions each (docs/rules/mcp.md)
@MainActor
public func serveStdio(_ ask: @escaping AskApp) async {
    // An output that nobody reads is an error of the write, no signal that ends us. Swift has `SIG_IGN` in a library of its own, which every start would load
    signal(SIGPIPE) { _ in }
    let output = Output(.standardOutput)
    let server = McpServer(ask: ask) { await output.write($0) }
    var splitter = LineSplitter()
    while true {
        switch readAvailable(STDIN_FILENO) {
            case .success(let bytes?): for line in splitter.add(bytes) { await server.receive(line) }
            case .success(nil): return // The caller ends the process now. It doesn't wait for a call that is on its way: nobody is there for the answer
            case .failure(let error): exit(EXIT_CODE_TWO, err: "Can't read from the client: \(error.localizedDescription)")
        }
    }
}

/// The only one that writes to stdout: whole lines, and nothing but messages
private actor Output {
    private let file: FileHandle
    init(_ file: FileHandle) { self.file = file }

    func write(_ message: Json) {
        var line = message.line
        line.append(lineFeed)
        do {
            try file.write(contentsOf: line)
        } catch {
            exit(EXIT_CODE_TWO, err: "Can't write to the client: \(error.localizedDescription)") // Most often it's gone
        }
    }
}

/// - Returns: what there is, after waiting for something. nil at the end
private func readAvailable(_ descriptor: Int32) -> Result<Data?, POSIXError> {
    var bytes = Data(count: 65536) // What a pipe of macOS holds at most
    while true {
        let count = unsafe bytes.withUnsafeMutableBytes { unsafe read(descriptor, $0.baseAddress, $0.count) }
        if count >= 0 { return .success(count == 0 ? nil : bytes.prefix(count)) }
        let error = POSIXError.last
        if error.code != .EINTR { return .failure(error) }
    }
}

private let lineFeed = UInt8(ascii: "\n")

/// Only at the byte `\n`: `AsyncLineSequence` splits at U+2028 too, which can be in the title of a window
struct LineSplitter {
    private var rest = Data()

    /// - Returns: the lines that are complete now, without the empty ones
    mutating func add(_ bytes: Data) -> [Data] {
        var lines: [Data] = []
        var start = bytes.startIndex
        while let end = bytes[start...].firstIndex(of: lineFeed) {
            rest.append(bytes[start ..< end])
            if !rest.isEmpty { lines.append(rest) }
            rest = Data()
            start = end + 1
        }
        rest.append(bytes[start...])
        return lines
    }
}
