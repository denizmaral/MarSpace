import Foundation

/// - Parameter error: of the call just before, if it isn't kept: every other call can change it
public func lastPosixError(_ error: Int32 = errno) -> String { POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO).localizedDescription }
