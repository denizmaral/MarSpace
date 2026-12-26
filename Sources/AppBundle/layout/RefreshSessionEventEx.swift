import Common

extension RefreshSessionEvent {
    /// For the system log, which every administrator of the Mac can read, and which is sent along with a diagnostic report: a command only has its name there. Its
    /// arguments are what the user, or a script of theirs, wrote. Which command is slow is told by its name and the numbers of its session.
    /// `description` has them, for the report of an error, which stays with the user
    var logDescription: String {
        switch self {
            case .socketServer(let args): "socketServer: \(type(of: args).info.kind.rawValue)"
            default: description
        }
    }
}
