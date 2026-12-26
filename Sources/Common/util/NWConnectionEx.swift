import Network
import Foundation

extension NWConnection {
    public func writeAtomic(_ msg: Codable, _ encoder: JSONEncoder = JSONEncoder()) async -> ((), error: NWError?) {
        await withCheckedContinuation { cont in
            sendAtomic(msg, encoder) { error in cont.resume(returning: ((), error)) }
        }
    }

    /// Queues the message (its length, then its JSON) and returns. Messages are sent in the order of the calls
    public func sendAtomic(_ msg: Codable, _ encoder: JSONEncoder = JSONEncoder(), completion: @escaping @Sendable (NWError?) -> Void) {
        let payload = Result { try encoder.encode(msg) }.getOrDie()
        var data = UInt32(payload.count).socketBytes
        data.append(payload)
        send(content: data, completion: .contentProcessed(completion))
    }

    /// Connects only to a socket that is known to be the user's. The path is in /tmp, where every user of the Mac can make a file, also before the server
    /// does. Who has the socket reads the commands and writes the answers, and the scripts of the user go on with them.
    ///
    /// Between the look at the file and the connection, no other user can put theirs in its place: in /tmp only its owner and root remove or replace a file.
    /// MarSpace replaces its own in one step, and never removes it (`startUnixSocketServer`). What is left is that root removes it just then, e.g. to
    /// clean up /tmp. Network.framework has no way to ask who the other end is
    ///
    /// - Parameter user: whose server it has to be
    public func initConnection(toServerOf user: uid_t = getuid()) async -> ((), error: InitConnectionError?) {
        guard case .unix(let path) = endpoint else { die("The server has a Unix socket, not \(endpoint)") }
        if let refusal = refusal(of: path, toServerOf: user) { return ((), refusal) }
        let error1 = await withCheckedContinuation { cont in
            let isDone = IsDone()
            stateUpdateHandler = { state in
                Task.startUnstructured {
                    let error: NWError?
                    switch state {
                        case .cancelled, .preparing, .setup: return
                        case .ready: error = nil
                        case .failed(let e), .waiting(let e): error = e
                        @unknown default: die("Unknown NWConnection.State: \(state)")
                    }
                    // Make sure to resume continuation only once
                    if await isDone.markAsDone().wasAlreadyDone {
                        return
                    }
                    self.stateUpdateHandler = nil
                    cont.resume(returning: error.map(InitConnectionError.nwError))
                }
            }
            start(queue: .global())
        }
        if error1 != nil { return ((), error1) }

        let error2 = await writeUInt32(SOCKET_PROTOCOL_VERSION).error
        if error2 != nil { return ((), error2.map(InitConnectionError.nwError)) }

        switch await self.readUInt32() {
            case .success(let serverVersion) where serverVersion != SOCKET_PROTOCOL_VERSION:
                let msg = """
                    Client SOCKET_PROTOCOL_VERSION: \(SOCKET_PROTOCOL_VERSION)
                    Server SOCKET_PROTOCOL_VERSION: \(serverVersion)

                    The client and server versions are incompatible. (Potential fix: restart MarSpace)
                    """
                return ((), .customError(withCliLinkAdvice(msg, executable: Bundle.main.executableURL, app: runningAppBundle())))
            case .success:
                return ((), nil)
            case .failure(let error):
                return ((), .nwError(error))
        }
    }

    public enum InitConnectionError: Sendable {
        case nwError(NWError)
        case customError(String)
    }

    private func read(bytes size: Int) async -> Result<Data, NWError> {
        var data = Data(capacity: size)
        while data.count < size {
            let remaining = size - data.count
            let chunk: Result<Data, NWError> = await withCheckedContinuation { cont in
                receive(minimumIncompleteLength: remaining, maximumLength: remaining) { data, context, isComplete, error in
                    cont.resume(returning: error.map(Result.failure) ?? Result.success(data ?? Data()))
                }
            }
            switch chunk {
                case .success(let chunk): data.append(chunk)
                case .failure: return chunk
            }
        }
        check(data.count == size)
        return .success(data)
    }

    public func readTillError() async {
        while true {
            let isError = await withCheckedContinuation { cont in
                receive(minimumIncompleteLength: 1, maximumLength: Int.max) { data, context, isComplete, error in
                    cont.resume(returning: error != nil || data == nil || data?.count == 0)
                }
            }
            if isError { return }
        }
    }

    public func readUInt32() async -> Result<UInt32, NWError> {
        await read(bytes: 4).map(UInt32.init(socketBytes:))
    }

    public func writeUInt32(_ int: UInt32) async -> ((), error: NWError?) {
        let data = int.socketBytes
        return await withCheckedContinuation { cont in
            send(content: data, completion: .contentProcessed { error in cont.resume(returning: ((), error)) })
        }
    }

    public func readNonAtomic() async -> Result<Data, NWError> {
        switch await readUInt32() {
            case .success(let count):
                return await read(bytes: Int(count))
            case .failure(let e):
                return .failure(e)
        }
    }
}

extension UInt32 {
    /// Its 4 bytes on the socket, the least significant first: the byte order of the Macs that the client and the server
    /// run on (arm64 and x86_64)
    var socketBytes: Data { Data((0 ..< 4).map { UInt8(truncatingIfNeeded: self >> ($0 * 8)) }) }

    init(socketBytes bytes: Data) {
        check(bytes.count == 4)
        self = bytes.reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }
}

/// nil: the file is there, and it's the user's. Of a link, the link itself is meant, not what it leads to. A file whose owner can't be told is refused with the
/// reason, also one that isn't there: another user can make it a moment later
private func refusal(of path: String, toServerOf user: uid_t) -> NWConnection.InitConnectionError? {
    var status = stat()
    guard unsafe lstat(path, &status) == 0 else { return .nwError(.posix(POSIXErrorCode(rawValue: errno) ?? .EIO)) }
    if status.st_uid == user { return nil }
    return .customError("\(path) belongs to another user of this Mac (\(status.st_uid)): it isn't the socket of your MarSpace. Nothing was sent to it")
}

private actor IsDone {
    private var isDone: Bool = false

    func markAsDone() -> (wasAlreadyDone: Bool, ()) {
        let old = isDone
        isDone = true
        return (old, ())
    }
}
