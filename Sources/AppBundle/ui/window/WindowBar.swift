import SwiftUI

/// The one bar: what leads back on the left, the places in the middle
struct WindowBar: View {
    let isOpen: Bool
    let health: Health
    @Environment(WindowModel.self) private var model
    @Namespace private var namespace
    /// The close, minimize and zoom buttons of the window
    private static let windowButtons: CGFloat = 86
    static let trailing: CGFloat = 16

    var body: some View {
        ZStack {
            // What the camera of the map moves past goes under the bar, not through its words
            Rectangle().fill(.ground).contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents(true).accessibilityHidden(true)
            HStack(spacing: 2) {
                ForEach(Array(zip(WindowPlace.allCases, "123456789")), id: \.0) { place, digit in
                    let isHere = model.place == place
                    Button { model.go(to: place) } label: {
                        Text(place.title)
                            .font(.body14.weight(.medium))
                            .foregroundStyle(isHere ? .text : .quiet)
                            .padding(.horizontal, 14)
                            .frame(height: 32)
                            .background { if isHere { Capsule().fill(.well).matchedGeometryEffect(id: "place", in: namespace) } }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(digit), modifiers: .command)
                    .help(Text(verbatim: "⌘\(digit)"))
                    .accessibilityAddTraits(isHere ? .isSelected : [])
                }
            }
            HStack {
                Button { model.stepBack() } label: {
                    ZStack {
                        Mark().opacity(isOpen ? 0 : 1).scaleEffect(isOpen ? 0.6 : 1)
                        Image(systemName: "chevron.left").font(.subtitle).foregroundStyle(.text).opacity(isOpen ? 1 : 0).offset(x: isOpen ? 0 : 8)
                    }
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
                }
                .buttonStyle(Pressed())
                .help("All workspaces")
                .accessibilityLabel("All workspaces")
                Spacer()
                Button(action: model.toggleSearch) {
                    Image(systemName: "magnifyingglass").font(.subtitle).foregroundStyle(.text).frame(width: 36, height: 32).contentShape(.rect)
                }
                .buttonStyle(Pressed())
                .keyboardShortcut("k", modifiers: .command)
                .help("Search ⌘K")
                .accessibilityLabel("Search")
                HealthButton(title: health.title, isOn: health.isOn, hasTrouble: !health.troubles.isEmpty, isOpen: model.isHealthShown, toggle: model.toggleHealth)
            }
            .padding(.leading, Self.windowButtons)
            .padding(.trailing, Self.trailing)
        }
        .frame(height: WindowGeometry.bar)
    }
}
