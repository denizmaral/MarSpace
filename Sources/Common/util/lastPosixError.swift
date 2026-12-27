import Foundation

/// Of the call just before
public func lastPosixError() -> String { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO).localizedDescription }
