import Common
import SwiftUI

/// The settings window: everything the user can configure, nothing to type into a file
struct SettingsView: View {
    @Bindable var model: SettingsModel
    /// Remembered: the window isn't kept while it's closed (see ``SettingsWindowController``), it opens where it was left
    @AppStorage("settingsPane") private var pane: SettingsPane = .general
    /// A pane is built when it's shown the first time and kept: switching back is instant. The others are never built
    @State private var visited: Set<SettingsPane> = []
    @State private var shortcutsState = ShortcutsPaneState()

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $pane) { pane in
                Label { Text(pane.title) } icon: { SettingsIconTile(symbol: pane.symbol, color: pane.color) }
                    .badge(model.problems(at: pane.problemLocation).count)
                    .tag(pane)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            let current = pane
            ZStack {
                ForEach(SettingsPane.allCases) { item in
                    if item == current || visited.contains(item) {
                        SettingsPaneView(model: model, pane: item, shortcutsState: shortcutsState)
                            .opacity(item == current ? 1 : 0)
                            .allowsHitTesting(item == current)
                            .accessibilityHidden(item != current)
                    }
                }
            }
            .navigationTitle(current.title)
            .toolbar {
                if current == .shortcuts { ShortcutsToolbar(state: shortcutsState, model: model) }
            }
        }
        .onChange(of: pane, initial: true) { visited.insert(pane) }
        .overlay(alignment: .bottom) {
            if let removal = model.removal {
                UndoBanner(message: removal.message, undo: model.undoRemoval)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.removal)
        .frame(minWidth: 820, minHeight: 580)
    }
}

/// "Rule deleted · Undo", for a few seconds after a removal
private struct UndoBanner: View {
    let message: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "trash").foregroundStyle(.secondary)
            Text(message)
            Button("Undo", action: undo).keyboardShortcut("z", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
    }
}

struct SettingsPaneView: View {
    @Bindable var model: SettingsModel
    let pane: SettingsPane
    let shortcutsState: ShortcutsPaneState

    var body: some View {
        switch pane {
            case .general: GeneralPane(general: $model.settings.general)
            case .appearance: AppearancePane(appearance: $model.settings.appearance)
            case .shortcuts: ShortcutsPane(model: model, state: shortcutsState)
            case .windowRules: WindowRulesPane(model: model)
            case .workspaces: WorkspacesPane(workspaces: $model.settings.workspaces, removing: model.removing)
            case .automation: AutomationPane(model: model)
        }
    }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, shortcuts, windowRules, workspaces, automation

    var id: Self { self }

    var title: String {
        switch self {
            case .general: "General"
            case .appearance: "Appearance"
            case .shortcuts: "Shortcuts"
            case .windowRules: "Window Rules"
            case .workspaces: "Workspaces"
            case .automation: "Automation"
        }
    }

    var symbol: String {
        switch self {
            case .general: "gearshape.fill"
            case .appearance: "paintbrush.pointed.fill"
            case .shortcuts: "command"
            case .windowRules: "macwindow.badge.plus"
            case .workspaces: "square.grid.2x2.fill"
            case .automation: "bolt.fill"
        }
    }

    var color: Color {
        switch self {
            case .general: .gray
            case .appearance: .purple
            case .shortcuts: .blue
            case .windowRules: .orange
            case .workspaces: .teal
            case .automation: .pink
        }
    }

    /// The prefix of ``SettingsProblem/location`` for the problems of the pane
    var problemLocation: String {
        switch self {
            case .general, .appearance: "-"
            case .shortcuts: "Shortcuts"
            case .windowRules: "Window rules"
            case .workspaces: "Workspaces"
            case .automation: "Automation"
        }
    }
}

/// The colored rounded square with a white symbol, like in System Settings
struct SettingsIconTile: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - General

private struct GeneralPane: View {
    @Binding var general: Settings.General
    @State private var showsNormalization = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $general.focusFollowsMouse) {
                    Text("Focus follows the mouse")
                    Text("A window gets the focus when the mouse enters it. Not on a floating workspace, where the windows overlap: click a window there")
                }
                Toggle(isOn: $general.startAtLogin) {
                    Text("Open at login")
                }
                Toggle(isOn: $general.automaticallyUnhideMacosHiddenApps) {
                    Text("Unhide hidden apps")
                    Text("Apps hidden with ⌘H come back right away, their windows keep their places")
                }
            }

            Section("New windows") {
                HStack(spacing: 12) {
                    ForEach(NewWindowPlacement.allCases, id: \.self) { placement in
                        PlacementCard(placement: placement, isSelected: general.newWindowPlacement == placement) {
                            general.newWindowPlacement = placement
                        }
                    }
                }
                .padding(.vertical, 4)
                Picker(selection: $general.newDialogOnHiddenWorkspace) {
                    ForEach(NewDialogOnHiddenWorkspace.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("Dialogs of windows on other workspaces")
                    Text("An app opens a dialog, e.g. an alert, while its window is on a workspace that isn't shown. Go to it: the workspace is shown and the dialog gets the focus, except in a fullscreen app. Wait there: the dialog stays with its window until you go there")
                }
            }

            Section("Layout") {
                Picker(selection: defaultLayout) {
                    ForEach(DefaultLayout.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("Workspace layout")
                    Text("A shortcut with “Switch the workspace layout” switches a workspace between tiling, scrolling and floating")
                }
                .pickerStyle(.segmented)
                LabeledContent("Scrolling column width") {
                    ValueSlider(value: $general.scrollingColumnWidth, limits: Settings.General.scrollingColumnWidthLimits)
                }
                Toggle(isOn: $general.animateScrolling) {
                    Text("Animate scrolling")
                    Text("The columns slide when the screen moves along them")
                }
                Toggle(isOn: $general.trackpadScrollsColumns) {
                    Text("Two fingers move through the columns")
                    Text("On a scrolling workspace, two fingers sideways on the trackpad go to the next column. Scrolling up and down stays with the apps")
                }
                if general.trackpadScrollsColumns {
                    Picker("While holding", selection: $general.trackpadScrollModifier) {
                        Text("No key").tag(Settings.TrackpadScrollModifier?.none)
                        Text("⌥ Option").tag(Settings.TrackpadScrollModifier?.some(.option))
                        Text("⌘ Command").tag(Settings.TrackpadScrollModifier?.some(.command))
                        Text("⌃ Control").tag(Settings.TrackpadScrollModifier?.some(.control))
                        Text("⇧ Shift").tag(Settings.TrackpadScrollModifier?.some(.shift))
                    }
                    .help("With a key, the apps keep two fingers sideways without it (e.g. back and forward in a browser)")
                    Toggle(isOn: $general.reverseTrackpadScrollDirection) {
                        Text("Reverse direction")
                        Text("The fingers going left bring the columns on the left. Off: the columns follow the scroll direction of macOS")
                    }
                }
                Picker("Orientation", selection: $general.defaultRootOrientation) {
                    Text("Automatic").tag(DefaultContainerOrientation.auto)
                    Text("Horizontal").tag(DefaultContainerOrientation.horizontal)
                    Text("Vertical").tag(DefaultContainerOrientation.vertical)
                }
                LabeledContent("Accordion padding") {
                    ValueSlider(value: $general.accordionPadding, limits: Settings.General.accordionPaddingLimits)
                }
                DisclosureGroup(isExpanded: $showsNormalization) {
                    Toggle("Merge containers with a single window", isOn: $general.flattenContainers)
                    Toggle("Alternate the orientation of nested containers", isOn: $general.oppositeOrientationForNestedContainers)
                } label: {
                    // The whole row toggles it, not only the chevron
                    Button { withAnimation(.snappy(duration: 0.2)) { showsNormalization.toggle() } } label: {
                        Text("Tree normalization").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Section("Dragging a window") {
                LabeledContent {
                    ValueSlider(value: $general.dragRearrangeDelay, limits: Settings.General.dragRearrangeDelayLimits)
                } label: {
                    Text("Hold to rearrange")
                    Text("A quick drag swaps two windows. Hold the mouse still this long while dragging to put the window next to another one, or along an edge of the screen")
                }
            }
        }
        .formStyle(.grouped)
    }

    /// The default layout of the workspaces: a tiling workspace with tiles or an accordion, scrolling, or floating
    private var defaultLayout: Binding<DefaultLayout> {
        Binding(
            get: {
                switch general.defaultWorkspaceLayout {
                    case .tiling: general.defaultRootLayout == .accordion ? .accordion : .tiles
                    case .scrolling: .scrolling
                    case .floating: .floating
                }
            },
            set: { choice in
                // One write: a binding read in an action can give the value of the last render, a second write would
                // undo the first (Floating → Tiles stayed Floating)
                var value = general
                switch choice {
                    case .tiles, .accordion:
                        value.defaultWorkspaceLayout = .tiling
                        value.defaultRootLayout = choice == .tiles ? .tiles : .accordion
                    case .scrolling: value.defaultWorkspaceLayout = .scrolling
                    case .floating: value.defaultWorkspaceLayout = .floating
                }
                general = value
            },
        )
    }
}

private enum DefaultLayout: CaseIterable {
    case tiles, accordion, scrolling, floating

    var title: String {
        switch self {
            case .tiles: "Tiles"
            case .accordion: "Accordion"
            case .scrolling: "Scrolling"
            case .floating: "Floating"
        }
    }
}

extension NewWindowPlacement: CaseIterable {
    static let allCases: [NewWindowPlacement] = [.dwindle, .balanced, .i3]

    var title: String {
        switch self {
            case .dwindle: "Split the focused window"
            case .balanced: "Split the largest window"
            case .i3: "Next to the focused window"
        }
    }
}

extension NewDialogOnHiddenWorkspace {
    var title: String {
        switch self {
            case .goToIt: "Go to it"
            case .waits: "Wait there"
        }
    }
}

/// A choice of new window placement, with a diagram of where the new window goes
private struct PlacementCard: View {
    let placement: NewWindowPlacement
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: 8) {
                diagram
                    .frame(height: 64)
                    .padding(8)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(placement.title)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2),
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The existing windows in gray, the new window in the accent color
    @ViewBuilder
    private var diagram: some View {
        let old = RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.secondary.opacity(0.35))
        let new = RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.accentColor.opacity(0.85))
        HStack(spacing: 3) {
            switch placement {
                case .dwindle:
                    old
                    VStack(spacing: 3) {
                        old
                        new
                    }
                case .balanced:
                    VStack(spacing: 3) {
                        old
                        new
                    }
                    old
                case .i3:
                    old
                    old
                    new
            }
        }
    }
}

// MARK: - Appearance

private struct AppearancePane: View {
    @Binding var appearance: Settings.Appearance
    @State private var linksScreenEdges = true

    var body: some View {
        Form {
            Section {
                LayoutPreview(appearance: appearance)
                    .frame(height: 170)
                    .listRowInsets(EdgeInsets())
            }

            Section("Gaps") {
                LabeledContent("Between windows") {
                    ValueSlider(value: Binding(
                        get: { appearance.gaps.innerHorizontal },
                        set: { value in
                            var gaps = appearance.gaps // One write, see GeneralPane.defaultLayout
                            (gaps.innerHorizontal, gaps.innerVertical) = (value, value)
                            appearance.gaps = gaps
                        },
                    ), limits: Settings.Appearance.Gaps.limits)
                }
                Toggle("Same gap at every screen edge", isOn: $linksScreenEdges)
                if linksScreenEdges {
                    LabeledContent("Screen edges") {
                        ValueSlider(value: Binding(
                            get: { appearance.gaps.outerTop },
                            set: { value in
                                var gaps = appearance.gaps // One write, see GeneralPane.defaultLayout
                                (gaps.outerTop, gaps.outerBottom, gaps.outerLeft, gaps.outerRight) = (value, value, value, value)
                                appearance.gaps = gaps
                            },
                        ), limits: Settings.Appearance.Gaps.limits)
                    }
                } else {
                    LabeledContent("Top") { ValueSlider(value: $appearance.gaps.outerTop, limits: Settings.Appearance.Gaps.limits) }
                    LabeledContent("Bottom") { ValueSlider(value: $appearance.gaps.outerBottom, limits: Settings.Appearance.Gaps.limits) }
                    LabeledContent("Left") { ValueSlider(value: $appearance.gaps.outerLeft, limits: Settings.Appearance.Gaps.limits) }
                    LabeledContent("Right") { ValueSlider(value: $appearance.gaps.outerRight, limits: Settings.Appearance.Gaps.limits) }
                }
                Toggle("No gaps around a single window", isOn: $appearance.gaps.noneAroundSingleWindow)
                    .help("A workspace with one tiling window: the window fills the screen")
            }

            Section("Focus border") {
                Toggle("Show a border around the focused window", isOn: $appearance.focusBorder.isEnabled)
                if appearance.focusBorder.isEnabled {
                    BorderColorEditor(color: $appearance.focusBorder.color)
                    LabeledContent("Width") { ValueSlider(value: $appearance.focusBorder.width, limits: Settings.Appearance.FocusBorder.widthLimits) }
                    LabeledContent("Corner radius") { ValueSlider(value: $appearance.focusBorder.radius, limits: Settings.Appearance.FocusBorder.radiusLimits) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            let gaps = appearance.gaps
            linksScreenEdges = Set([gaps.outerTop, gaps.outerBottom, gaps.outerLeft, gaps.outerRight]).count == 1
        }
    }
}

private struct BorderColorEditor: View {
    @Binding var color: BorderColor

    private enum Style: Hashable { case solid, gradient }

    var body: some View {
        Picker("Color", selection: Binding<Style>(
            get: { if case .solid = color { .solid } else { .gradient } },
            set: { style in
                switch (style, color) {
                    case (.solid, .gradient(let start, _, _)): color = .solid(start)
                    case (.gradient, .solid(let solid)): color = .gradient(start: solid, end: ARGB(0xEE00_FF99), direction: .topLeftToBottomRight)
                    default: break
                }
            },
        )) {
            Text("Solid").tag(Style.solid)
            Text("Gradient").tag(Style.gradient)
        }
        .pickerStyle(.segmented)
        switch color {
            case .solid(let value):
                ColorPicker("Border color", selection: argbBinding(value) { color = .solid($0) }, supportsOpacity: true)
            case .gradient(let start, let end, let direction):
                ColorPicker("From", selection: argbBinding(start) { color = .gradient(start: $0, end: end, direction: direction) }, supportsOpacity: true)
                ColorPicker("To", selection: argbBinding(end) { color = .gradient(start: start, end: $0, direction: direction) }, supportsOpacity: true)
                Picker("Direction", selection: Binding(
                    get: { direction },
                    set: { color = .gradient(start: start, end: end, direction: $0) },
                )) {
                    Label("Top left to bottom right", systemImage: "arrow.down.right").tag(BorderColor.GradientDirection.topLeftToBottomRight)
                    Label("Top right to bottom left", systemImage: "arrow.down.left").tag(BorderColor.GradientDirection.topRightToBottomLeft)
                }
        }
    }

    private func argbBinding(_ value: ARGB, set: @escaping (ARGB) -> Void) -> Binding<Color> {
        Binding(get: { value.color }, set: { set(ARGB($0)) })
    }
}

/// A desktop with three windows: the gaps and the focus border as they are set
private struct LayoutPreview: View {
    let appearance: Settings.Appearance

    var body: some View {
        GeometryReader { geometry in
            // A 1440 pt wide screen, scaled to the preview
            let scale = geometry.size.width / 1440
            let gaps = appearance.gaps
            let inner = CGFloat(gaps.innerHorizontal) * scale
            let innerVertical = CGFloat(gaps.innerVertical) * scale
            ZStack {
                LinearGradient(colors: [.indigo.opacity(0.55), .teal.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                HStack(spacing: inner) {
                    MockWindow(border: appearance.focusBorder, scale: scale, isFocused: true)
                    VStack(spacing: innerVertical) {
                        MockWindow(border: appearance.focusBorder, scale: scale, isFocused: false)
                        MockWindow(border: appearance.focusBorder, scale: scale, isFocused: false)
                    }
                }
                .padding(.top, CGFloat(gaps.outerTop) * scale)
                .padding(.bottom, CGFloat(gaps.outerBottom) * scale)
                .padding(.leading, CGFloat(gaps.outerLeft) * scale)
                .padding(.trailing, CGFloat(gaps.outerRight) * scale)
            }
        }
        .animation(.snappy, value: appearance)
        .accessibilityLabel("Preview of the gaps and the focus border")
    }
}

private struct MockWindow: View {
    let border: Settings.Appearance.FocusBorder
    let scale: CGFloat
    let isFocused: Bool

    var body: some View {
        let radius = CGFloat(border.radius) * scale
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(.background)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 3) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.8)).frame(width: 5, height: 5) }
                }
                .padding(6)
            }
            .overlay {
                if isFocused && border.isEnabled {
                    let width = max(1, CGFloat(border.width) * scale)
                    RoundedRectangle(cornerRadius: radius + width / 2, style: .continuous)
                        .strokeBorder(border.color.style, lineWidth: width)
                        .padding(-width)
                }
            }
            .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
    }
}

extension BorderColor {
    var style: AnyShapeStyle {
        switch self {
            case .solid(let color): AnyShapeStyle(color.color)
            case .gradient(let start, let end, let direction):
                AnyShapeStyle(LinearGradient(
                    colors: [start.color, end.color],
                    startPoint: direction == .topLeftToBottomRight ? .topLeading : .topTrailing,
                    endPoint: direction == .topLeftToBottomRight ? .bottomTrailing : .bottomLeading,
                ))
        }
    }
}

extension ARGB {
    var color: Color {
        Color(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: Double((value >> 24) & 0xFF) / 255,
        )
    }

    init(_ color: Color) {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? .white
        func byte(_ component: CGFloat) -> UInt32 { UInt32((min(max(component, 0), 1) * 255).rounded()) }
        self.init(byte(nsColor.alphaComponent) << 24 | byte(nsColor.redComponent) << 16 | byte(nsColor.greenComponent) << 8
            | byte(nsColor.blueComponent))
    }
}

/// A slider with its value next to it
struct ValueSlider: View {
    @Binding var value: Int
    let limits: SettingLimits

    var body: some View {
        HStack(spacing: 10) {
            Slider(
                value: Binding(get: { Double(value) }, set: { value = Int(($0 / Double(limits.step)).rounded()) * limits.step }),
                in: Double(limits.range.lowerBound) ... Double(limits.range.upperBound),
            )
            .frame(minWidth: 160)
            Text("\(value) \(limits.unit.rawValue)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
        }
    }
}
