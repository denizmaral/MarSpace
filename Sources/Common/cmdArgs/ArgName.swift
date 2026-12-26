/// The names of the arguments of all commands. A flag has the name that the user writes, a positional argument the one that its command gives it: users don't see it,
/// the texts show what can be written there (`ArgValue.forms`)
enum ArgName: String, Sendable {
    case all = "--all"
    case allKeys = "--all-keys"
    case appBundleId = "--app-bundle-id"
    case autoBackAndForth = "--auto-back-and-forth"
    case boundaries = "--boundaries"
    case boundariesAction = "--boundaries-action"
    case configPath = "--config-path"
    case count = "--count"
    case current = "--current"
    case dfsIndex = "--dfs-index"
    case dryRun = "--dry-run"
    case empty = "--empty"
    case failIfFullscreen = "--fail-if-fullscreen"
    case failIfMacosNativeFullscreen = "--fail-if-macos-native-fullscreen"
    case failIfNoop = "--fail-if-noop"
    case focusFollowsWindow = "--focus-follows-window"
    case focused = "--focused"
    case forEveryWindow = "--for-every-window"
    case forNextDetectedWindow = "--for-next-detected-window"
    case format = "--format"
    case get = "--get"
    case ignoreFloating = "--ignore-floating"
    case json = "--json"
    case keys = "--keys"
    case macosNativeHidden = "--macos-native-hidden"
    case majorKeys = "--major-keys"
    case mode = "--mode"
    case monitor = "--monitor"
    case mouse = "--mouse"
    case noGui = "--no-gui"
    case noOuterGaps = "--no-outer-gaps"
    case noSendInitial = "--no-send-initial"
    case noStdin = "--no-stdin"
    case pid = "--pid"
    case quitIfLastWindow = "--quit-if-last-window"
    case root = "--root"
    case stderr = "--stderr"
    case stdin = "--stdin"
    case swapFocus = "--swap-focus"
    case visible = "--visible"
    case warningsAsErrors = "--warnings-as-errors"
    case windowId = "--window-id"
    case workspace = "--workspace"
    case wrapAround = "--wrap-around"

    // Positional
    case amount
    case binding
    case callback
    case change
    case dfsStep
    case dimension
    case direction
    case events
    case layouts
    case level
    case monitorPatterns
    case mouseTarget
    case operation
    case shellExpression
    case state
    case step
    case targetMode
    case text
    case variable
    case workspaceName
}

extension [ArgName] {
    /// How the lists are printed, whatever is in them
    static let ofTheOutput: Self = [.format, .count, .json]
}
