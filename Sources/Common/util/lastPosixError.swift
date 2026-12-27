import Foundation

/// - Parameter error: of the call just before, if it isn't kept: every other call can change it
public func lastPosixError(_ error: Int32 = errno) -> String { POSIXError(number: error).localizedDescription }

extension POSIXError {
    /// Of the call just before
    public static var last: POSIXError { POSIXError(number: errno) }

    fileprivate init(number: Int32) { self.init(POSIXErrorCode(rawValue: number) ?? .EIO) }
}
