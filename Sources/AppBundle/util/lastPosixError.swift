import Foundation

/// Of the call just before
func lastPosixError() -> String { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO).localizedDescription }
