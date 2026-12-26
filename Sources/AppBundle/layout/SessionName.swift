import Common

/// What a session is called in the system log, which isn't only the user's. Every line that names a session takes it from here, and no other text: the
/// event itself has the arguments of its command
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

    var description: String { "\(kind.rawValue) \(event.logDescription)" }
}

extension RefreshSessionEvent {
    /// A command has its name only: its arguments are what the user, or a script of theirs, wrote. Which command is slow is told by its name and the numbers of
    /// its session. No `default`: whoever adds an event decides here whether its text is the user's
    fileprivate var logDescription: String {
        switch self {
            case .socketServer(let args): "socketServer: \(type(of: args).info.kind.rawValue)"
            case .ax, .globalObserver: description // The name of a notification of macOS
            case .globalObserverLeftMouseUp, .menuBarButton, .deskAction, .settingsChanged, .hotkeyBinding, .startup, .resetManipulatedWithMouse,
                 .focusFollowsMouse, .popupRecheck, .frameReadBack, .trackpadScroll, .appAnswered: description
        }
    }
}
