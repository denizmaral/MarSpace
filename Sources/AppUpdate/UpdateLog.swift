import Common
import Foundation
import os

public let updateLogger = Logger(subsystem: aeroSpaceAppId, category: "update")

/// A step of an update: a signpost and a line in the log with its duration and the memory after it, an error above its limit
enum UpdateStep: String {
    case download, verification, staging, swap

    /// nil: it takes as long as the network does
    private var limit: Duration? {
        switch self {
            case .download: nil
            case .verification: .seconds(1) // 82 ms measured for the app of 0.0.7
            case .staging: .seconds(30) // Give back what was left (the list of 148 images: 80 ms), mount, copy, detach: 0.8 to 9.8 s measured, 10.9 s for the first mount of an image
            case .swap: .milliseconds(100) // 0.4 to 0.6 ms measured
        }
    }

    private static let signposter = OSSignposter(logger: updateLogger)

    func measured<T, Failure: Error>(_ body: () throws(Failure) -> T) throws(Failure) -> T {
        let end = begin()
        defer { end("") }
        return try body()
    }

    func measured<T, Failure: Error>(_ body: () async throws(Failure) -> T) async throws(Failure) -> T {
        let end = begin()
        defer { end("") }
        return try await body()
    }

    /// - Returns: ends the step. What it's called with goes to the end of the line
    func begin() -> (_ details: String) -> Void {
        let start = ContinuousClock.now
        let interval = Self.signposter.beginInterval("update step", "\(rawValue, privacy: .public)")
        return { details in
            Self.signposter.endInterval("update step", interval)
            let duration = ContinuousClock.now - start
            let message = "\(rawValue): ms=\(Int(duration / .milliseconds(1))) footprintMB=\(MemoryFootprint.megabytes ?? -1)\(details)"
            if let limit, duration > limit {
                updateLogger.error("slow: \(message, privacy: .public)")
            } else {
                updateLogger.notice("\(message, privacy: .public)")
            }
        }
    }
}
