import Common

extension Settings.WindowRule {
    /// Where it isn't in the list of the rules
    @MainActor
    var title: String { "\(condition.app) opens" }
}

extension Settings.WindowCondition {
    @MainActor
    var app: String { appBundleId.map(AppCatalog.name(of:)) ?? "Any app" }

    /// Beside the app. nil: nothing else
    @MainActor
    var summary: String? {
        let parts = [
            appBundleId.flatMap { AppCatalog.isInstalled($0) ? nil : "not on this Mac" },
            windowTitlePattern.map { "title contains \($0)" },
            appNamePattern.map { "app name contains \($0)" },
            workspace.map { "on workspace \($0)" },
            duringStartup.map { $0 ? "only while MarSpace starts" : "not while MarSpace starts" },
        ].compactMap(\.self).joined(separator: ", ")
        return parts.isEmpty ? nil : parts.prefix(1).uppercased() + parts.dropFirst()
    }
}
