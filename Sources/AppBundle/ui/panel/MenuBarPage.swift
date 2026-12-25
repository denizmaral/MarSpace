import Common
import SwiftUI

/// Everything about the menu bar item: how it shows the workspaces, and which ones, where it has a row of them
struct MenuBarPage: View {
    @EnvironmentObject private var viewModel: TrayMenuModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            StylePicker()
            // The chosen style, not one that is previewed: nothing moves under the mouse
            if viewModel.experimentalUISettings.displayStyle.showsStrip { StripEditor().transition(.opacity) }
        }
        .onDisappear { viewModel.previewMenuBarStyle(nil) } // The mouse doesn't leave the cards when the page goes
    }
}

/// The styles of the menu bar item, each one as it would look now, and the details of the one under the mouse (the menu
/// bar shows it then), or of the chosen one
private struct StylePicker: View {
    @EnvironmentObject private var viewModel: TrayMenuModel
    @Environment(\.colorScheme) private var colorScheme: ColorScheme
    @State private var previews = StylePreviews()

    var body: some View {
        let selected = viewModel.experimentalUISettings.displayStyle // Not the one that is previewed
        let detailed = viewModel.previewStyle ?? selected
        let isDark = colorScheme == .dark
        VStack(alignment: .leading, spacing: 10) {
            PaneTitle(title: "Style")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ForEach(MenuBarStyle.allCases) { style in
                    StyleCard(style: style, isSelected: style == selected, image: previews.image(viewModel.menuBarStateForPreview(in: style), isDark: isDark)) {
                        Motion.surface.run { viewModel.experimentalUISettings.displayStyle = style }
                    }
                }
            }
            StyleDetails(style: detailed, image: previews.image(viewModel.menuBarStateForPreview(in: detailed), isDark: isDark)).padding(.horizontal, 4)
        }
    }
}

/// The menu bar item in every style, for the cards. The picker is evaluated whenever the mouse goes to another card: a
/// style is drawn again only when what it shows changes
@MainActor
private final class StylePreviews {
    private var drawn: [MenuBarStyle: (state: MenuBarState, isDark: Bool, image: CGImage?)] = [:]

    /// - Returns: the item at twice its size in points
    func image(_ state: MenuBarState, isDark: Bool) -> CGImage? {
        if let drawn = drawn[state.style], drawn.state == state, drawn.isDark == isDark { return drawn.image }
        let image = MenuBarItemContent(state: state, transition: nil, color: isDark ? .white : .black).cgImage
        drawn[state.style] = (state, isDark, image)
        return image
    }
}

extension CGImage {
    /// Of a menu bar item (see ``StylePreviews``): its size in the menu bar
    fileprivate var sizeOfTheItem: CGSize { CGSize(width: width / 2, height: height / 2) }
}

/// A style: the menu bar item as it would look now, scaled down if it's wider than the card, and its name. The rest is
/// told once, under the cards (``StyleDetails``)
private struct StyleCard: View {
    let style: MenuBarStyle
    let isSelected: Bool
    let image: CGImage?
    let select: () -> Void
    @EnvironmentObject private var viewModel: TrayMenuModel
    @State private var isPointed = false

    private static let shape = RoundedRectangle(cornerRadius: Corner.picture, style: .continuous)
    private static let widestItem: CGFloat = 140

    var body: some View {
        Button(action: select) {
            VStack(spacing: 6) {
                Group {
                    if let image {
                        let scale = min(1, Self.widestItem / max(image.sizeOfTheItem.width, 1))
                        Image(decorative: image, scale: 2).resizable()
                            .frame(width: image.sizeOfTheItem.width * scale, height: image.sizeOfTheItem.height * scale)
                    }
                }
                .frame(height: MenuBarItemContent.height / 2)
                Text(style.title).font(.micro).foregroundStyle(isSelected ? .text : .quiet).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background { Self.shape.fill(.well).opacity(isSelected || isPointed ? 1 : Pale.pointed) }
            .overlay { Self.shape.strokeBorder(.accent, lineWidth: Line.strong).opacity(isSelected ? 1 : 0) }
            .contentShape(Self.shape)
        }
        .buttonStyle(Pressed())
        .onPointer { isInside in
            Motion.press.run { isPointed = isInside }
            // The menu bar shows the style while the mouse is over it. The next card may come first: only its own
            if isInside {
                viewModel.previewMenuBarStyle(style)
            } else if viewModel.previewStyle == style {
                viewModel.previewMenuBarStyle(nil)
            }
        }
        // What the details under the cards show for the style under the mouse: VoiceOver has no mouse
        .accessibilityLabel(style.title)
        .accessibilityValue(["shows \(style.encodingsText)", image.map { "\(Int($0.sizeOfTheItem.width)) points wide" }].compactMap(\.self).joined(separator: ", "))
        .accessibilityHint(Text(style.explanation))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What a style shows of the workspaces, how wide it is in the menu bar now, and what it is: for one style, not on
/// every card. As high as two lines for the last, also when it takes one: the window of the panel doesn't change its
/// height under the mouse
private struct StyleDetails: View {
    let style: MenuBarStyle
    let image: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(style.title).foregroundStyle(.text)
                Text("shows \(style.encodingsText)")
                Spacer(minLength: 4)
                if let image { Text("\(Int(image.sizeOfTheItem.width)) pt").monospacedDigit().help("Its width in the menu bar now") }
            }
            .lineLimit(1)
            // Two lines of text, whatever the text: the room that `lineLimit` reserves is a point less than they take
            Text(" \n ")
                .frame(maxWidth: .infinity, alignment: .leading)
                .hidden()
                .overlay(alignment: .topLeading) { Text(style.explanation).lineLimit(2) }
        }
        .font(.micro)
        .foregroundStyle(.quiet)
        .accessibilityHidden(true) // The cards tell it
    }
}

/// What a style of the menu bar item tells about the workspaces, for the details of the style in the panel
enum MenuBarStyleEncoding: CaseIterable, Hashable {
    case names
    case windowCount
    case apps
    case monitors

    var title: String {
        switch self {
            case .names: "names"
            case .windowCount: "windows"
            case .apps: "apps"
            case .monitors: "monitors"
        }
    }
}

extension MenuBarStyle {
    var encodings: [MenuBarStyleEncoding] {
        switch self {
            case .systemText, .pills, .dots: [.names, .monitors]
            case .panes, .skyline: [.names, .windowCount, .monitors]
            case .shelf: [.names, .apps, .monitors]
            case .workspaceApps, .deck: [.names, .apps]
            case .map: [.names, .windowCount]
            case .dial: [.names]
        }
    }

    /// "names, windows, monitors"
    var encodingsText: String { encodings.map(\.title).joined(separator: ", ") }
}
