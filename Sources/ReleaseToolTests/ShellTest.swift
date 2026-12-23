@testable import ReleaseTool
import Testing

struct ShellTest {
    /// `swift run` of swiftly sets them for the tool, and `xcodebuild` failed with them
    @Test func aCommandDoesntGetTheToolchainThatRunsTheTool() {
        let environment = ["PATH": "/usr/bin", "TOOLCHAINS": "org.swift.644202612011a", "SDKROOT": "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"]
        #expect(process(["env"], in: nil, environment: environment).environment == ["PATH": "/usr/bin"])
    }
}
