import Darwin
import Foundation

/// How the code came here. It holds addresses only: that takes microseconds. Their names take milliseconds, and are looked up when somebody reads
/// them, i.e. for a crash report
public struct StackTrace: Sendable, CustomStringConvertible {
    private let addresses: [UInt]

    public static var now: Self { Self(addresses: Thread.callStackReturnAddresses.map(\.uintValue)) }

    public var description: String {
        let pointers = unsafe addresses.map { unsafe UnsafeMutableRawPointer(bitPattern: $0) }
        guard let names = unsafe backtrace_symbols(pointers, Int32(pointers.count)) else { return "no memory for the names" }
        defer { unsafe free(names) } // One block, with the texts in it
        return unsafe pointers.indices.lazy.map { unsafe names[$0].map { unsafe String(cString: $0) } ?? "?" }.joined(separator: "\n")
    }
}
