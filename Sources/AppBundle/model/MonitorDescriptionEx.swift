import Common

extension MonitorDescription {
    func resolveMonitorInfo(sortedMonitors: [MonitorInfo]) -> MonitorInfo? {
        switch self {
            case .sequenceNumber(let number): sortedMonitors.getOrNil(atIndex: number - 1)
            case .main: sortedMonitors.main
            case .pattern(let regex): sortedMonitors.first { $0.name.contains(caseInsensitiveRegex: regex) }
            case .secondary:
                sortedMonitors.takeIf { $0.count == 2 }?
                    .first { $0.position != sortedMonitors.main?.position }
        }
    }
}

extension [MonitorInfo] {
    /// The first one while the displays are configured, and none is at (0, 0) yet
    var main: MonitorInfo? { first(where: \.isMain) ?? first }
}
