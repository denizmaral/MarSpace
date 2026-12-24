import SwiftUI

/// The color of the border: a few to choose from, and any other one
struct BorderColorRow: View {
    let title: String
    @Binding var color: BorderColor
    @State private var isOpen = false

    private var isPreset: Bool { BorderColor.presets.contains { $0.color == color } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(title).font(.body14).foregroundStyle(.text)
                Spacer(minLength: 0)
                ForEach(BorderColor.presets, id: \.title) { preset in
                    swatch(preset.color.style, title: preset.title, isChosen: !isOpen && preset.color == color) {
                        color = preset.color
                        isOpen = false
                    }
                }
                swatch(isPreset ? AnyShapeStyle(Self.anyColor) : color.style, title: "Another color", isChosen: isOpen || !isPreset) { isOpen = true }
            }
            if isOpen || !isPreset { editor }
        }
        .padding(.vertical, 6)
        .paneRow()
    }

    private static let anyColor = AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center)

    private func swatch(_ style: AnyShapeStyle, title: String, isChosen: Bool, _ choose: @escaping () -> Void) -> some View {
        Button { Motion.surface.run(choose) } label: {
            Circle().fill(style).frame(width: 22, height: 22).padding(4)
                .overlay { Circle().strokeBorder(.accent, lineWidth: 2).opacity(isChosen ? 1 : 0) }
                .contentShape(.circle)
        }
        .buttonStyle(Pressed())
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    @ViewBuilder
    private var editor: some View {
        Segmented(title: "Kind of color", options: [(false, Text("One color")), (true, Text("Two colors"))], selection: $color.isGradient)
        switch color {
            case .solid(let value): picker("Color", value) { .solid($0) }
            case .gradient(let start, let end, let direction):
                picker("From", start) { .gradient(start: $0, end: end, direction: direction) }
                picker("To", end) { .gradient(start: start, end: $0, direction: direction) }
                Segmented(title: "Direction", options: [
                    (.topLeftToBottomRight, Text(Image(systemName: "arrow.down.right")).accessibilityLabel("To the bottom right")),
                    (.topRightToBottomLeft, Text(Image(systemName: "arrow.down.left")).accessibilityLabel("To the bottom left")),
                ], selection: Binding(get: { direction }, set: { color = .gradient(start: start, end: end, direction: $0) }))
        }
    }

    private func picker(_ title: String, _ value: ARGB, _ change: @escaping (ARGB) -> BorderColor) -> some View {
        ColorPicker(selection: Binding(get: { value.color }, set: { color = change(ARGB($0)) }), supportsOpacity: true) {
            Text(title).font(.body14).foregroundStyle(.text).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension BorderColor {
    /// Its first color stays
    fileprivate var isGradient: Bool {
        get { if case .gradient = self { true } else { false } }
        set {
            switch self {
                case .solid(let color) where newValue: self = .gradient(start: color, end: Self.secondColor, direction: .topLeftToBottomRight)
                case .gradient(let start, _, _) where !newValue: self = .solid(start)
                default: break
            }
        }
    }

    private static let secondColor = ARGB(0xEE00_FF99)
}
