import Common
import Foundation
import MachO
import Testing

/// SwiftUI and AppKit behave as they did in the SDK that the program is linked with. In a test that is the program that loads the tests, and it comes with the toolchain
struct TestHostTest {
    @Test func testTheTestsRunWithTheBehaviorOfAMacOsThatMarSpaceRunsOn() throws {
        let host = try #require(unsafe _dyld_get_image_header(0).flatMap { unsafe sdk(of: $0) })
        let tests = try #require(unsafe sdk(of: #dsohandle.assumingMemoryBound(to: mach_header.self)))
        // SwiftPM writes the oldest macOS that MarSpace runs on as the SDK of the tests: the program can't be older than that. It can be a little older than the SDK of the
        // selected Xcode, also the one of Apple: it's linked with the SDK before the one that it comes with
        #expect(
            host.major >= tests.major,
            "MarSpace runs on macOS \(tests) or later, and the tests run in a program that is linked with the SDK \(host): SwiftUI behaves as it never does in the app. Use ./swift-test.sh or /usr/bin/swift test",
        )
    }

    private struct Sdk: CustomStringConvertible {
        let major: UInt32
        let minor: UInt32
        var description: String { "\(major).\(minor)" }
    }

    /// nil: the image doesn't say it
    private func sdk(of image: UnsafePointer<mach_header>) -> Sdk? {
        var command = unsafe UnsafeRawPointer(image).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in unsafe 0 ..< image.pointee.ncmds {
            let header = unsafe command.loadUnaligned(as: load_command.self)
            if header.cmd == LC_BUILD_VERSION {
                let version = unsafe command.loadUnaligned(as: build_version_command.self).sdk // xxxx.yy.zz in nibbles
                return Sdk(major: version >> 16, minor: version >> 8 & 0xFF)
            }
            unsafe command = command.advanced(by: Int(header.cmdsize))
        }
        return nil
    }
}
