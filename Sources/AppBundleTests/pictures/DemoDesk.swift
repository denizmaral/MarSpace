@testable import AppBundle
import AppKit
import Common
import HotKey
import SwiftUI

/// An invented desk, which every picture of the README is taken of: apps that every Mac has, on workspaces where one would look for them.
/// The windows are placed by MarSpace, with the settings that a new installation starts with
@MainActor
struct DemoDesk {
    enum App: String, CaseIterable {
        case terminal = "com.apple.Terminal"
        case xcode = "com.apple.dt.Xcode"
        case safari = "com.apple.Safari"
        case notes = "com.apple.Notes"
        case mail = "com.apple.mail"
        case calendar = "com.apple.iCal"
        case messages = "com.apple.MobileSMS"
        case music = "com.apple.Music"
        case photos = "com.apple.Photos"
        case preview = "com.apple.Preview"
        case maps = "com.apple.Maps"

        var name: String {
            switch self {
                case .terminal: "Terminal"
                case .xcode: "Xcode"
                case .safari: "Safari"
                case .notes: "Notes"
                case .mail: "Mail"
                case .calendar: "Calendar"
                case .messages: "Messages"
                case .music: "Music"
                case .photos: "Photos"
                case .preview: "Preview"
                case .maps: "Maps"
            }
        }
    }

    let store: SettingsStore
    private let apps: [App: TestApp]
    // periphery:ignore - Desk has it weakly
    private let watch: DeskWatch
    /// In the order in which they were opened
    private var windows: [(window: TestWindow, app: App)] = []

    static var settings: AppBundle.Settings {
        var settings = AppBundle.Settings.defaults
        settings.general.centersFocusedColumn = true // One sees that there are more columns
        let rules: [(App, String)] = [(.terminal, "T"), (.xcode, "T"), (.mail, "M"), (.calendar, "C"), (.messages, "S")]
        settings.windowRules = IdentifiedList(rules.map { .init(condition: .init(appBundleId: $0.rawValue), actions: [.moveWindowToWorkspace($1)]) })
        return settings
    }

    /// - Parameter monitors: side by side. The first one is the main one
    init(monitors: [(name: String, size: CGSize)]) {
        setUpWorkspacesForTests()
        setTestMonitors(
            monitors.reduce(into: []) { rects, monitor in
                rects.append(Rect(topLeftX: rects.last?.maxX ?? 0, topLeftY: 0, width: monitor.size.width, height: monitor.size.height))
            },
            names: monitors.map(\.name),
        )
        gcMonitors()
        store = SettingsStore(settings: Self.settings, repository: nil, applyToEngine: { _ in })
        config = Self.settings.compile().config
        config.animatesScrolling = false // The frames are where they go right away
        EngineState.shared.isEnabled = true
        EngineState.shared.mayControlWindows = true // Only of this process: otherwise there are the steps to the permission
        watch = Desk.shared.watch(.all, pixels: CGSize(width: 10000, height: 10000)) // Finer than any picture that is drawn of it
        apps = Dictionary(uniqueKeysWithValues: App.allCases.enumerated().map { index, app in
            (app, TestApp(pid: pid_t(1000 + index), name: app.name, bundleUrl: NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.rawValue)))
        })
    }

    /// Opens a window on the workspace that has the focus, like an app does
    @discardableResult
    mutating func open(_ app: App, _ title: String) async throws -> TestWindow {
        let window = TestWindow.new(id: OpaqueWindowId(UInt64(windows.count + 1)), parent: globalFocus.workspace.floatingWindowsContainer, app: apps[app].orDie())
        window.titleForTest = title
        windows.append((window, app))
        window.landNativeFocusForTest()
        try await run("layout tiling")
        return window
    }

    func focus(_ window: TestWindow) async throws { try await run("focus --window-id \(window.windowId.rawId)") }

    /// The windows of the workspace that is shown on the main monitor, where the map has them: also the columns beyond the edges of the screen
    var shown: [DesktopScene.Shown] {
        let picture = Desk.shared.picture
        guard let workspace = picture.workspace(shownOnMonitor: 0), let size = picture.monitors.first?.size, let places = workspace.places else { return [] }
        return workspace.frontToBack.reversed().compactMap { id in
            guard let place = places[id], let (window, app) = windows.first(where: { $0.window.windowId == id }) else { return nil }
            let frame = CGRect(x: place.minX * size.width, y: place.minY * size.height, width: place.width * size.width, height: place.height * size.height)
            return .init(id: id, app: app, title: window.titleForTest ?? "", frame: frame, isFocused: workspace.isFocused && id == workspace.frontToBack.first)
        }
    }

    /// Like the CLI
    func run(_ command: String) async throws {
        let result = try await runLightSession(.hotkeyBinding, .forceRun) { await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin) }
        check(result.exitCode.rawValue == 0, "\(command): \(result.stderr)")
    }

    /// The shortcut does what it does in a new installation
    func press(_ keys: KeyChord) async throws {
        let bindings = config.modes[mainModeId].orDie().bindings.values
        let binding = bindings.first { $0.keyCode == keys.key && $0.modifiers == keys.modifiers.eventFlags }.orDie("\(KeyLabels.symbols(keys)) does nothing")
        try await runShortcut(.forceRun) { binding.commands }
    }

    /// The window of MarSpace on this desk, which is never shown
    func window<Result>(_ size: CGSize, _ scheme: ColorScheme, _ use: @MainActor (NSWindow, WindowModel) async throws -> Result) async throws -> Result {
        let suite = "DemoDesk"
        let defaults = UserDefaults(suiteName: suite).orDie()
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = WindowController(store: store, defaults: defaults)
        let window = controller.makeWindow()
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.setContentSize(size)
        return try await use(window, controller.model.orDie())
    }

    /// Goes to the workspace and opens the apps there
    @discardableResult
    mutating func open(_ workspace: String, onTheOtherMonitor: Bool = false, _ apps: [(App, String)]) async throws -> [TestWindow] {
        try await run("workspace \(workspace)")
        if onTheOtherMonitor { try await run("move-workspace-to-monitor next") }
        var windows: [TestWindow] = []
        for (app, title) in apps { try await windows.append(open(app, title)) }
        return windows
    }

    /// The apps that are open all day
    private mutating func openMail() async throws {
        try await open("C", [(.calendar, "This week"), (.maps, "Hiking trails")])
        try await open("N", [(.notes, "For the weekend")])
        try await open("S", [(.messages, "Family")])
        try await open("A", [(.music, "Library")])
        try await open("M", [(.mail, "Inbox")])
    }

    /// What somebody has open who writes software and answers mail
    static func ofTwoMonitors() async throws -> DemoDesk {
        var desk = DemoDesk(monitors: [("Built-in Retina Display", CGSize(width: 1728, height: 1079)), ("Studio Display", CGSize(width: 2560, height: 1415))])
        try await desk.openMail()
        try await desk.open("B", onTheOtherMonitor: true, [(.safari, "Weather"), (.safari, "Train timetable")])
        try await desk.open("P", onTheOtherMonitor: true, [(.photos, "Library"), (.music, "Listen Now")])
        try await desk.run("pop-out")
        let columns = try await desk.open("R", onTheOtherMonitor: true, [(.safari, "Swift documentation"), (.preview, "The hut above the lake.pdf"), (.notes, "Reading notes"), (.safari, "Release notes")])
        try await desk.run("workspace-layout scrolling")
        try await desk.focus(columns[1])
        try await desk.open("W", onTheOtherMonitor: true, [(.notes, "Draft"), (.preview, "Slides.pdf")])
        let tiles = try await desk.open("T", onTheOtherMonitor: true, [(.terminal, "swift test"), (.xcode, "Forecast.swift"), (.safari, "Weather"), (.terminal, "git log")])
        try await desk.focus(tiles[0])
        return desk
    }

    static func ofOneMonitor(_ size: CGSize) async throws -> DemoDesk {
        var desk = DemoDesk(monitors: [("Built-in Retina Display", size)])
        try await desk.openMail()
        return desk
    }
}
