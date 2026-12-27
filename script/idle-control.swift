import Foundation
import os

// For ./measure-mcp.sh: what macOS makes a waiting program do that logs and has tasks, as `marspace mcp` does. It wakes them all when a log reader of any program
// starts or ends, 0.3 to 0.6 million instructions each time (macOS 27.2.1). Whatever `marspace mcp` does beyond that is its own
await Task { Logger(subsystem: "idle-control", category: "control").debug("started") }.value
while let line = readLine() { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
