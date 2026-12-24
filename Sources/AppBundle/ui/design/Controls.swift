import SwiftUI

/// A box of rows (``paneRow()``) with hairlines between them. The one kind of box there is
struct Pane<Content: View>: View {
    var title: String? = nil
    var note: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { PaneTitle(title: title, note: note) }
            Group(subviews: content) { rows in
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Rectangle().fill(.line).frame(height: PaneLine.height).padding(.leading, 16) }
                        row
                    }
                }
                .background(.pane, in: .rect(cornerRadius: Corner.pane, style: .continuous))
            }
        }
    }
}

/// Over a ``Pane``, or over what stands without one
struct PaneTitle: View {
    let title: String
    var note: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subtitle).foregroundStyle(.text).accessibilityAddTraits(.isHeader)
            if let note { Text(note).note() }
        }
        .padding(.horizontal, 4)
    }
}

/// Between two rows of a ``Pane``
enum PaneLine {
    static let height: CGFloat = 1
}

extension Text {
    /// A line about what stands next to it
    func note() -> some View { font(.caption13).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }
}

extension View {
    func paneRow() -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
    }
}

/// What it is on the left, its control on the right
struct LabeledRow<Trail: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder let trail: Trail

    var body: some View {
        HStack(spacing: 12) {
            RowTitle(title: title, note: note)
            Spacer(minLength: 12)
            trail
        }
        .paneRow()
    }
}

/// What a row is about
struct RowTitle: View {
    let title: String
    var note: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body14).foregroundStyle(.text)
            if let note { Text(note).note() }
        }
    }
}

/// Words with a ground that travels to the chosen one
struct Segmented<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, label: Text)]
    @Binding var selection: Value
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { Motion.surface.run { selection = option.value } } label: {
                    option.label
                        .font(.caption13.weight(.medium))
                        .foregroundStyle(isSelected ? .text : .quiet)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background {
                            if isSelected {
                                Capsule().fill(.chosen).shadow(color: .black.opacity(0.12), radius: 1.5, y: 0.5).matchedGeometryEffect(id: "ground", in: namespace)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.well, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// A switch in the accent color of macOS. Its knob stretches while it's pressed, and slides over
struct Switch: View {
    let title: String
    @Binding var isOn: Bool
    private static let size = CGSize(width: 46, height: 26)

    var body: some View {
        Button { Motion.settle.run { isOn.toggle() } } label: { EmptyView() }
            .buttonStyle(Look(isOn: isOn))
            .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }

    private struct Look: ButtonStyle {
        let isOn: Bool
        private static let edge: CGFloat = 2.5

        func makeBody(configuration: Configuration) -> some View {
            Capsule()
                .fill(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.track))
                .frame(width: Switch.size.width, height: Switch.size.height)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                        .frame(width: configuration.isPressed ? 30 : 25, height: Switch.size.height - 2 * Self.edge)
                        .padding(Self.edge)
                }
                .contentShape(.capsule)
                .animation(Motion.press.allowed, value: configuration.isPressed)
        }
    }
}

/// A number: a track, a knob, and the value in digits of equal width
struct NumberSlider<Accessory: View>: View {
    let title: String
    @Binding var value: Int
    let limits: SettingLimits
    /// Beside the value
    @ViewBuilder let accessory: Accessory
    private let knob: CGFloat = 18

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.body14).foregroundStyle(.text)
                Spacer()
                Text("\(value) \(limits.unit.rawValue)").font(.caption13).monospacedDigit().foregroundStyle(.quiet)
                accessory
            }
            track
        }
    }

    private var track: some View {
        GeometryReader { geometry in
            let way = geometry.size.width - knob
            let part = min(max(CGFloat(value - limits.range.lowerBound) / CGFloat(limits.range.count - 1), 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.track).frame(height: 5)
                Capsule().fill(.tint).frame(width: way * part + knob / 2, height: 5)
                Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 2, y: 1).frame(width: knob, height: knob).offset(x: way * part)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if way > 0 { set(CGFloat(limits.range.lowerBound) + (drag.location.x - knob / 2) / way * CGFloat(limits.range.count - 1)) }
            })
        }
        .frame(height: 20)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { Double(value) }, set: { set($0) }), in: Double(limits.range.lowerBound) ... Double(limits.range.upperBound), step: Double(limits.step)) {
                Text(title)
            }
        }
    }

    private func set(_ exact: CGFloat) {
        let step = CGFloat(limits.step)
        let next = Int((exact / step).rounded() * step).coerce(in: limits.range)
        if next != value { value = next }
    }
}

extension NumberSlider where Accessory == EmptyView {
    init(title: String, value: Binding<Int>, limits: SettingLimits) {
        self.init(title: title, value: value, limits: limits) {}
    }
}

/// What is chosen, and a menu with the rest
struct Choice<Items: View>: View {
    let title: String
    let value: String
    var ink: Ink = .quiet
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: { ChoiceLabel(value: value, ink: ink) }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
            .accessibilityLabel(title)
            .accessibilityValue(value)
    }
}

/// Words that open a menu
struct ChoiceLabel: View {
    let value: String
    var ink: Ink = .quiet

    var body: some View {
        HStack(spacing: 6) {
            Text(value).font(.body14).foregroundStyle(ink).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.micro).foregroundStyle(.faint).accessibilityHidden(true) // Not a menu of its own
        }
        .contentShape(.rect)
    }
}

extension Choice {
    /// One of the values
    init<Value: Hashable>(title: String, options: [(value: Value, label: String)], selection: Binding<Value>) where Items == ChoiceOptions<Value> {
        self.init(title: title, value: options.first { $0.value == selection.wrappedValue }?.label ?? "") {
            ChoiceOptions(title: title, options: options, selection: selection)
        }
    }
}

/// The chosen one has a check mark
struct ChoiceOptions<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        Picker(title, selection: $selection) { ForEach(options, id: \.value) { Text($0.label).tag($0.value) } }.pickerStyle(.inline).labelsHidden()
    }
}

/// Words that can be typed
struct Field: View {
    let title: String
    @Binding var text: String
    var prompt = ""
    var font = Font.body14

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt).foregroundStyle(.faint)).inWell(font)
    }
}

extension View {
    /// The ground of what can be typed
    func inWell(_ font: Font) -> some View {
        textFieldStyle(.plain).labelsHidden().font(font).foregroundStyle(.text)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(.well, in: .rect(cornerRadius: Corner.highlight, style: .continuous))
    }
}

/// Several can be on
struct Chip: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { Motion.surface.run { isOn.toggle() } } label: {
            Text(title)
                .font(.caption13.weight(.medium))
                .foregroundStyle(isOn ? .onAccent : .quiet)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(isOn ? .accent : .well, in: .capsule)
        }
        .buttonStyle(Pressed())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Beside what it's about, or under it
struct QuietButton: View {
    let title: String
    let symbol: String
    /// Where there is no room for the words
    var isSymbolOnly = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.caption13.weight(.medium)).accessibilityHidden(true)
                if !isSymbolOnly { Text(title).font(.body14) }
            }
            .foregroundStyle(.quiet)
            .lineLimit(1)
            .frame(minWidth: 24)
            .frame(height: 32)
            .contentShape(.rect)
        }
        .buttonStyle(Pressed())
        .accessibilityLabel(title)
    }
}

/// Takes something out of a row
struct RemoveButton: View {
    let what: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.micro).foregroundStyle(.faint).frame(width: 24, height: 24).contentShape(.rect) }
            .buttonStyle(Pressed())
            .accessibilityLabel("Remove \(what)")
    }
}

/// The one main button of a page
struct MainButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { MainLabel(title: title) }.buttonStyle(Pressed())
    }
}

/// How the main button of a page looks, also where it opens a menu
struct MainLabel: View {
    let title: String
    var symbol: String? = nil
    /// Where there is no room for the words
    var isSymbolOnly = false

    var body: some View {
        HStack(spacing: 8) {
            // Alone it has the name: a menu whose label is all hidden isn't there for VoiceOver
            if let symbol { Image(systemName: symbol).font(.caption13.weight(.semibold)).accessibilityLabel(title).accessibilityHidden(!isSymbolOnly) }
            if !isSymbolOnly { Text(title).font(.body14.weight(.semibold)) }
        }
        .foregroundStyle(.onAccent)
        .lineLimit(1)
        .padding(.horizontal, isSymbolOnly ? 0 : 18)
        .frame(minWidth: Self.height)
        .frame(height: Self.height)
        .background(.accent, in: .capsule)
        .contentShape(.capsule)
    }

    static let height: CGFloat = 36
}

/// What is pressed gives way a little
struct Pressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1).animation(Motion.press.allowed, value: configuration.isPressed)
    }
}

/// Over the page, for a while: what just happened or didn't, and what can be done about it
struct FloatingNote: View {
    let message: String
    var button: (title: String, press: () -> Void)? = nil
    private static let height: CGFloat = 40
    /// A longer message has more lines
    private static let width: CGFloat = 520

    var body: some View {
        HStack(spacing: 16) {
            Text(message).font(.body14).foregroundStyle(.text).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
            if let button {
                Button(action: button.press) {
                    Text(button.title).font(.body14.weight(.semibold)).foregroundStyle(.text).frame(height: Self.height).contentShape(.rect)
                }
                .buttonStyle(Pressed())
            }
        }
        .frame(minHeight: Self.height)
        .padding(.horizontal, 20)
        .frame(maxWidth: Self.width)
        .fixedSize(horizontal: true, vertical: false)
        .floats(Capsule(), shadow: 16)
    }
}

extension View {
    /// Over the page, with a line around it. Only its ground has the shadow, not what is written on it
    func floats(_ shape: some InsettableShape, shadow: CGFloat) -> some View {
        background { shape.fill(.floating).shadow(color: .black.opacity(0.35), radius: shadow, y: shadow / 2) }
            .overlay { shape.strokeBorder(.lineStrong, lineWidth: 1).allowsHitTesting(false) }
    }
}

/// The mark of MarSpace: three tiles as it splits them
struct Mark: View {
    var body: some View {
        HStack(spacing: 2) {
            RoundedRectangle(cornerRadius: Corner.mark, style: .continuous)
            VStack(spacing: 2) {
                RoundedRectangle(cornerRadius: Corner.mark, style: .continuous)
                RoundedRectangle(cornerRadius: Corner.mark, style: .continuous).opacity(0.45)
            }
        }
        .foregroundStyle(.text)
        .frame(width: 20, height: 16)
        .accessibilityHidden(true)
    }
}
