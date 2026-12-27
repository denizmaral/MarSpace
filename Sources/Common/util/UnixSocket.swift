import Darwin
import Foundation

/// The client's end of a Unix socket. Reading and writing wait on a thread of Swift's pool, never on the main one: a process has one connection at a time
///
/// Not Network.framework: after its first connection it watches the network for as long as the process lives. A `marspace mcp` that waits for its agent woke up every
/// few seconds because of it (./measure-mcp.sh)
struct UnixSocket: Sendable {
    private let descriptor: Int32

    @concurrent
    static func connect(to path: String) async -> Result<UnixSocket, POSIXError> {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return .failure(POSIXError(.ENAMETOOLONG)) }
        withUnsafeMutableBytes(of: &address.sun_path) { unsafe $0.copyBytes(from: bytes) }

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return .failure(.last) }
        let result = UnixSocket(descriptor: descriptor)
        var yes: Int32 = 1 // A server that is gone is an error of the write, no signal that ends us
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        guard unsafe setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0,
              withUnsafePointer(to: &address, { unsafe $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { unsafe Darwin.connect(descriptor, $0, size) } }) == 0
        else {
            let error = POSIXError.last
            result.close()
            return .failure(error)
        }
        return .success(result)
    }

    /// The user whose process listens
    var owner: Result<uid_t, POSIXError> {
        var user = uid_t()
        var group = gid_t()
        return unsafe getpeereid(descriptor, &user, &group) == 0 ? .success(user) : .failure(.last)
    }

    @concurrent
    func write(_ data: Data) async -> ((), error: POSIXError?) {
        var rest = data
        while !rest.isEmpty {
            let count = unsafe rest.withUnsafeBytes { unsafe Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if count >= 0 { rest = rest.dropFirst(count) } else if errno != EINTR { return ((), .last) }
        }
        return ((), nil)
    }

    /// - Returns: exactly so many bytes. If the server closes the connection before, it's an error
    @concurrent
    func read(bytes size: Int) async -> Result<Data, POSIXError> {
        var data = Data(count: size)
        var done = 0
        while done < size {
            let count = unsafe data.withUnsafeMutableBytes { unsafe Darwin.read(descriptor, $0.baseAddress?.advanced(by: done), size - done) }
            if count == 0 { return .failure(POSIXError(.ECONNRESET)) }
            if count > 0 { done += count } else if errno != EINTR { return .failure(.last) }
        }
        return .success(data)
    }

    func close() { _ = Darwin.close(descriptor) }
}
