import Common

/// What a session is called in the system log, which isn't only the user's. Every line that names a session takes it from here: the kind of the
/// session and its event, whose description has no arguments of a command
struct SessionName: Sendable, CustomStringConvertible {
    enum Kind: String {
        /// Read-only: it doesn't use the queue
        case query
        case light
        case heavy
    }

    private let kind: Kind
    private let event: RefreshSessionEvent

    init(_ kind: Kind, _ event: RefreshSessionEvent) {
        self.kind = kind
        self.event = event
    }

    var description: String { "\(kind.rawValue) \(event)" }
}
