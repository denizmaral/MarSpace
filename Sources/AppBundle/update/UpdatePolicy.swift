/// Whether MarSpace looks for a new version by itself. It installs one only on a click
enum UpdatePolicy: String, Codable, Sendable, CaseIterable {
    /// Only when the user asks for it
    case manual
    /// After the start and then once a day. A new version is told once
    case notify

    var checksByItself: Bool {
        switch self {
            case .manual: false
            case .notify: true
        }
    }

    var title: String {
        switch self {
            case .manual: "Only when I ask"
            case .notify: "Check once a day"
        }
    }
}
