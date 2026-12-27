import Foundation

/// A message as it's on the socket, in both directions: its length, then its JSON (dev-docs/socket-protocol.adoc)
public func socketMessage(_ message: some Encodable, _ encoder: JSONEncoder) -> Data {
    let payload = Result { try encoder.encode(message) }.getOrDie()
    return UInt32(payload.count).socketBytes + payload
}

extension UInt32 {
    /// Its 4 bytes on the socket, the least significant first: the byte order of the Macs that the client and the server
    /// run on (arm64 and x86_64)
    public var socketBytes: Data { Data((0 ..< 4).map { UInt8(truncatingIfNeeded: self >> ($0 * 8)) }) }

    public static let socketSize = MemoryLayout<UInt32>.size

    public init(socketBytes bytes: Data) {
        check(bytes.count == Self.socketSize)
        self = bytes.reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }
}
