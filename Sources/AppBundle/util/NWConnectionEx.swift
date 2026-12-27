import Common
import Foundation
import Network

/// The end of the server. The client has a plain socket (`ServerConnection`)
extension NWConnection {
    func writeAtomic(_ msg: Codable, _ encoder: JSONEncoder = JSONEncoder()) async -> ((), error: NWError?) {
        await withCheckedContinuation { cont in
            sendAtomic(msg, encoder) { error in cont.resume(returning: ((), error)) }
        }
    }

    /// Queues the message (its length, then its JSON) and returns. Messages are sent in the order of the calls
    func sendAtomic(_ msg: Codable, _ encoder: JSONEncoder = JSONEncoder(), completion: @escaping @Sendable (NWError?) -> Void) {
        send(content: socketMessage(msg, encoder), completion: .contentProcessed(completion))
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

    func readTillError() async {
        while true {
            let isError = await withCheckedContinuation { cont in
                receive(minimumIncompleteLength: 1, maximumLength: Int.max) { data, context, isComplete, error in
                    cont.resume(returning: error != nil || data == nil || data?.count == 0)
                }
            }
            if isError { return }
        }
    }

    func readUInt32() async -> Result<UInt32, NWError> {
        await read(bytes: UInt32.socketSize).map(UInt32.init(socketBytes:))
    }

    func writeUInt32(_ int: UInt32) async -> ((), error: NWError?) {
        let data = int.socketBytes
        return await withCheckedContinuation { cont in
            send(content: data, completion: .contentProcessed { error in cont.resume(returning: ((), error)) })
        }
    }

    func readNonAtomic() async -> Result<Data, NWError> {
        switch await readUInt32() {
            case .success(let count):
                return await read(bytes: Int(count))
            case .failure(let e):
                return .failure(e)
        }
    }
}
